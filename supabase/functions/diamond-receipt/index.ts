type Purchase = {
  transaction_id: string;
  product_id: string;
  quantity: string;
  app_account_token?: string;
  cancellation_date?: string;
  cancellation_date_ms?: string;
};

type AppleReceipt = {
  status: number;
  environment?: string;
  receipt?: { bundle_id: string; in_app?: Purchase[] };
  latest_receipt_info?: Purchase[];
};

async function verifyAtApple(receipt: string, sandbox: boolean): Promise<AppleReceipt> {
  const endpoint = sandbox
    ? "https://sandbox.itunes.apple.com/verifyReceipt"
    : "https://buy.itunes.apple.com/verifyReceipt";
  const response = await fetch(endpoint, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ "receipt-data": receipt }),
    signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Error("Apple verification unavailable");
  return await response.json();
}

type QAOrder = {
  transactionID?: unknown;
  productID?: unknown;
  purchasedAt?: unknown;
  signature?: unknown;
};

async function enrolledKeys(owner: string, origin: string, headers: Record<string, string>): Promise<string[]> {
  const response = await fetch(origin + "/rest/v1/rpc/qa_wallet_verification_keys", {
    method: "POST", headers, body: JSON.stringify({ person: owner }),
  });
  if (!response.ok) throw new Error("QA enrollment unavailable");
  return await response.json();
}

// Xcode's test receipt certificate is shared by all Xcode installations.
// Only a separately enrolled simulator may attest a local StoreKit purchase.
async function verifyQAOrder(order: QAOrder, owner: string, origin: string, headers: Record<string, string>) {
  const { transactionID, productID, purchasedAt, signature } = order;
  const error = (status: number, message: string) => Response.json({ message }, { status });
  if (typeof transactionID !== "string" || !/^(0|[1-9][0-9]{0,19})$/.test(transactionID) ||
      typeof productID !== "string" || !/^[a-zA-Z0-9._-]{1,255}$/.test(productID) ||
      typeof signature !== "string" || !/^[A-Za-z0-9+/]{86}==$/.test(signature) ||
      typeof purchasedAt !== "string" || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(purchasedAt)) {
    return error(400, "Invalid purchase.");
  }
  const timestamp = Date.parse(purchasedAt);
  if (!Number.isFinite(timestamp) || new Date(timestamp).toISOString() !== purchasedAt ||
      timestamp > Date.now() + 5 * 60 * 1000) return error(400, "Invalid purchase date.");

  const keys = await enrolledKeys(owner, origin, headers);
  const message = new TextEncoder().encode([
    "tati-xcode-purchase-v1", Deno.env.get("TATI_BUNDLE_ID") ?? "app.tati.travel",
    owner.toLowerCase(), productID, transactionID, purchasedAt,
  ].join("\n"));
  const bytes = (value: string) => Uint8Array.from(atob(value), char => char.charCodeAt(0));
  for (const publicKey of keys) {
    const signer = await crypto.subtle.importKey("raw", bytes(publicKey), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
    const verified = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, signer, bytes(signature), message);
    if (!verified) continue;
    const credit = await fetch(origin + "/rest/v1/rpc/credit_verified_xcode_purchase", {
      method: "POST", headers, body: JSON.stringify({
        person: owner, sku: productID, transaction_id: transactionID, purchased_at: purchasedAt, verification_key: publicKey,
      }),
    });
    if (!credit.ok || await credit.json() !== true) return error(422, "This purchase could not be recorded.");
    return Response.json({ transaction: transactionID, product: productID, environment: "Xcode", credited: true });
  }
  return error(403, "This device is not authorized to verify this purchase.");
}

Deno.serve(async (req) => {
  const fail = (status: number, message: string) => Response.json({ message }, { status });
  if (req.method !== "POST") return fail(405, "Use POST.");
  try {
    const origin = Deno.env.get("SUPABASE_URL")!;
    const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const authorization = req.headers.get("Authorization");
    if (!authorization) return fail(401, "Sign in again.");
    const account = await fetch(origin + "/auth/v1/user", { headers: { apikey: key, Authorization: authorization } });
    if (!account.ok) return fail(401, "Sign in again.");
    const { id } = await account.json();
    const headers = { apikey: key, Authorization: "Bearer " + key, "Content-Type": "application/json" };
    const body = await req.json();
    if (body?.action === "checkTestPurchase") {
      const keys = await enrolledKeys(id, origin, headers);
      const eligible = body.environment === "sandbox" ? keys.length > 0 :
        body.environment === "xcode" && typeof body.publicKey === "string" && keys.includes(body.publicKey);
      return Response.json({ eligible });
    }
    if (body?.environment === "xcode") return await verifyQAOrder(body, id, origin, headers);
    const { receipt, transaction, product } = body;
    if (typeof receipt !== "string" || !receipt.length || receipt.length > 1000000 ||
        typeof transaction !== "string" || !/^[0-9]{1,32}$/.test(transaction) ||
        typeof product !== "string" || !/^[a-z0-9._-]{1,255}$/i.test(product)) {
      return fail(400, "Invalid purchase.");
    }
    const catalog = await fetch(origin + "/rest/v1/recharge_tiers?select=product_id&diamonds=gt.0&product_id=eq." + encodeURIComponent(product), { headers });
    if (!catalog.ok) return fail(503, "The package catalog is temporarily unavailable.");
    if ((await catalog.json()).length !== 1) return fail(422, "This package is unavailable.");

    let apple = await verifyAtApple(receipt, false);
    const sandbox = apple.status === 21007;
    if (sandbox) apple = await verifyAtApple(receipt, true);
    const environment = sandbox ? "Sandbox" : "Production";
    if (apple.status !== 0 || apple.environment !== environment ||
        apple.receipt?.bundle_id !== (Deno.env.get("TATI_BUNDLE_ID") ?? "app.tati.travel")) {
      return fail(422, "This receipt could not be verified.");
    }

    const matches = [...(apple.receipt?.in_app ?? []), ...(apple.latest_receipt_info ?? [])]
      .filter((item) => item.transaction_id === transaction);
    if (!matches.length) return Response.json({ transaction, credited: false, refreshReceipt: true });
    if (matches.some((item) => item.product_id !== product || Number(item.quantity) !== 1 ||
        item.cancellation_date || item.cancellation_date_ms ||
        (item.app_account_token && item.app_account_token.toLowerCase() !== id.toLowerCase())) ||
        !matches.some((item) => item.app_account_token?.toLowerCase() === id.toLowerCase())) {
      return fail(422, "This purchase could not be matched to your account.");
    }

    const credit = await fetch(origin + "/rest/v1/rpc/credit_verified_purchase", {
      method: "POST", headers,
      body: JSON.stringify({ person: id, sku: product, apple_id: transaction, environment }),
    });
    if (!credit.ok || (await credit.json()) !== true) return fail(503, "Your purchase is awaiting verification.");
    return Response.json({ transaction, product, environment, credited: true });
  } catch {
    return fail(503, "Your purchase is awaiting verification.");
  }
});
