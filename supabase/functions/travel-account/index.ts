const origin = Deno.env.get("SUPABASE_URL")!;
const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = { apikey: service, Authorization: "Bearer " + service, "Content-Type": "application/json" };
const reply = (status: number, message: string) => Response.json({ message }, { status });

async function allowed(key: string, maximum: number) {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(key));
  const limitKey = Array.from(new Uint8Array(bytes), n => n.toString(16).padStart(2, "0")).join("");
  const r = await fetch(origin + "/rest/v1/rpc/travel_limit", { method: "POST", headers: admin, body: JSON.stringify({ limit_key: limitKey, maximum, seconds: 3600 }) });
  return r.ok && (await r.json()) === true;
}

async function signIn(email: string, password: string, ip: string) {
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254 || !password) {
    return reply(400, "Enter your email and password.");
  }
  if (!await allowed("sign-in:" + ip, 120)) return reply(429, "Please try again later.");
  const auth = await fetch(origin + "/auth/v1/token?grant_type=password", {
    method: "POST",
    headers: { apikey: Deno.env.get("SUPABASE_ANON_KEY")!, "Content-Type": "application/json" },
    body: JSON.stringify({ email, password }),
  });
  const result = await auth.json();
  if (auth.ok) {
    return Response.json(result, { headers: { "Cache-Control": "no-store" } });
  }
  if (auth.status === 429) return reply(429, "Please try again later.");
  if (auth.status >= 500) return reply(503, "The account service is unavailable.");
  if (result.error_code === "invalid_credentials") {
    if (!await allowed("sign-in-failed:" + email, 10)) return reply(429, "Please try again later.");
    const check = await fetch(origin + "/rest/v1/rpc/travel_registration_available", {
      method: "POST", headers: admin, body: JSON.stringify({ candidate_email: email }),
    });
    if (!check.ok) return reply(503, "The account service is unavailable.");
    if (await check.json() === true) {
      return Response.json({ code: "registration_available" }, { status: 404, headers: { "Cache-Control": "no-store" } });
    }
  }
  return reply(401, "Please check your email and password, or sign in again.");
}

Deno.serve(async req => {
  if (req.method !== "POST") return reply(405, "Use POST.");
  try {
    const input = await req.json();
    if (input.action === "sign_in") {
      const ip = req.headers.get("cf-connecting-ip") ?? req.headers.get("x-real-ip") ?? "shared";
      return await signIn(String(input.email ?? "").trim().toLowerCase(), typeof input.password === "string" ? input.password : "", ip);
    }
    if (input.action === "register") {
      const email = String(input.email ?? "").trim().toLowerCase();
      const password = input.password;
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254 || typeof password !== "string" || !password.length || password.length > 128 || !["tati-2026-12-01", "tati-2026-12-02"].includes(input.consent)) return reply(400, "Check your email, password and agreement selection.");
      const ip = req.headers.get("cf-connecting-ip") ?? req.headers.get("x-real-ip") ?? "shared";
      if (!await allowed("register:" + ip, 15) || !await allowed("email:" + email, 6)) return reply(429, "Please try again later.");
      const r = await fetch(origin + "/auth/v1/admin/users", { method: "POST", headers: admin, body: JSON.stringify({ email, password, email_confirm: true, user_metadata: { accepted_revision: input.consent } }) });
      if (!r.ok) {
        const failure = await r.json();
        if (failure.error_code === "email_exists" || failure.error_code === "user_already_exists") {
          return reply(409, "This email is already registered. Sign in with your password.");
        }
        if (r.status >= 500) return reply(503, "The account service is unavailable.");
        return reply(400, "Could not create this account. Check your email and use at least six password characters.");
      }
      return reply(201, "Account created.");
    }
    if (input.action !== "delete") return reply(400, "Unknown request.");
    const token = req.headers.get("Authorization") ?? "";
    const r = await fetch(origin + "/auth/v1/user", { headers: { apikey: service, Authorization: token } });
    if (!r.ok) return reply(401, "Sign in again.");
    const user = await r.json();
    if (typeof input.password !== "string") return reply(403, "Enter your password.");
    const check = await fetch(origin + "/auth/v1/token?grant_type=password", {method:"POST",headers:admin,body:JSON.stringify({email:user.email,password:input.password})});
    if (!check.ok) return reply(403, "Check your password.");
    // The Storage API owns object deletion. Removing metadata directly leaves bytes behind.
    for (const bucket of ["travel-media", "chat-media"]) {
      const folders = [user.id + "/"];
      while (folders.length) {
        const prefix = folders.pop()!;
        const objects: string[] = [];
        for (let offset = 0; ; offset += 100) {
          const list = await fetch(origin + "/storage/v1/object/list/" + bucket, {
            method: "POST", headers: admin,
            body: JSON.stringify({ prefix, limit: 100, offset, sortBy: { column: "name", order: "asc" } }),
          });
          if (!list.ok) return reply(503, "Please try deleting your account again.");
          const entries = await list.json();
          for (const entry of entries) {
            if (!entry.name || entry.name.includes("/") || entry.name === "." || entry.name === "..") {
              return reply(503, "Please try deleting your account again.");
            }
            if (entry.id) objects.push(prefix + entry.name);
            else folders.push(prefix + entry.name + "/");
          }
          if (entries.length < 100) break;
        }
        for (let i = 0; i < objects.length; i += 100) {
          const removed = await fetch(origin + "/storage/v1/object/" + bucket, {
            method: "DELETE", headers: admin, body: JSON.stringify({ prefixes: objects.slice(i, i + 100) }),
          });
          if (!removed.ok) return reply(503, "Please try deleting your account again.");
        }
      }
    }
    const deletion = await fetch(origin+"/auth/v1/admin/users/"+encodeURIComponent(user.id), {method:"DELETE",headers:admin});
    return deletion.ok ? reply(200,"Account deleted.") : reply(503,"Please try again.");
  } catch { return reply(503, "The account service is unavailable. Please try again."); }
});
