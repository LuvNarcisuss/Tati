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
    const { receipt, transaction, product } = await req.json();
    if (typeof receipt !== "string" || !receipt.length || receipt.length > 1000000 ||
        typeof transaction !== "string" || !/^[0-9]{1,32}$/.test(transaction) ||
        typeof product !== "string" || !/^[a-z0-9._-]{1,255}$/i.test(product)) {
      return fail(400, "Invalid purchase.");
    }
    const headers = { apikey: key, Authorization: "Bearer " + key, "Content-Type": "application/json" };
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
