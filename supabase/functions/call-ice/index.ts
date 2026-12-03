Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return new Response(null, { status: 405 });

  const authorization = req.headers.get("Authorization");
  if (!authorization) return new Response(null, { status: 401 });

  const origin = Deno.env.get("SUPABASE_URL")!;
  const headers = { apikey: Deno.env.get("SUPABASE_ANON_KEY")!, Authorization: authorization };
  const user = await fetch(origin + "/auth/v1/user", { headers });
  if (!user.ok) return new Response(null, { status: user.status >= 500 ? 503 : 401 });

  const payload = await req.json().catch(() => null);
  // Older clients did not include the peer. They can still negotiate a direct connection.
  if (payload?.peer === undefined) return Response.json([]);
  if (typeof payload.peer !== "string" ||
      !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(payload.peer)) {
    return new Response(null, { status: 400 });
  }

  const permission = await fetch(origin + "/rest/v1/rpc/can_contact", {
    method: "POST",
    headers: { ...headers, "Content-Type": "application/json" },
    body: JSON.stringify({ peer: payload.peer }),
  });
  if (!permission.ok) return new Response(null, { status: permission.status === 401 ? 401 : 503 });
  if (await permission.json() !== true) {
    return Response.json({ message: "Follow each other to message or call." }, { status: 403 });
  }

  const address = Deno.env.get("TATI_TURN_URL");
  const secret = Deno.env.get("TATI_TURN_SECRET");
  if (!address || !secret) return Response.json([]);
  const { id } = await user.json();
  const username = String(Math.floor(Date.now() / 1000) + 3600) + ":" + id;
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-1" }, false, ["sign"]);
  const bytes = new Uint8Array(await crypto.subtle.sign("HMAC", key, encoder.encode(username)));
  return Response.json([{ urls: [address], username, credential: btoa(String.fromCharCode(...bytes)) }]);
});
