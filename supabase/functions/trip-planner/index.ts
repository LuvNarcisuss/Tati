const defaultModel = "openai/gpt-oss-120b";
const instructions = "You are Tati's travel planner. Answer travel questions concisely in plain English. Group itineraries by day. Ask for missing preferences. Do not invent availability, opening times or bookings.";

function fail(status: number, message: string) {
  return Response.json({ message }, { status });
}

async function providerFailure(response: Response) {
  const body = await response.json().catch(() => null);
  const error = body?.error;
  // Only log known diagnostic codes. Provider messages can include parts of the request.
  const knownCodes = [
    "invalid_api_key", "invalid_api_key_format", "model_not_found", "model_decommissioned",
    "model_permission_blocked_org", "model_permission_blocked_project", "rate_limit_exceeded",
    "organization_restricted", "insufficient_quota", "billing_error", "unsupported_country_region_territory",
    "model_access_denied", "permission_denied", "service_unavailable",
  ];
  const code = knownCodes.includes(error?.code) ? error.code : "unspecified";
  console.warn("trip-planner: Groq HTTP " + response.status + " (" + code + ")");

  if (response.status === 429) return fail(429, "The trip planner is busy. Please try again later.");
  if (response.status === 401 || code === "invalid_api_key") {
    return fail(503, "The trip planner could not connect to its AI service. Please try again later.");
  }
  if (response.status === 403 || response.status === 404 || code.startsWith("model_")) {
    return fail(503, "The AI service could not provide the selected travel model. Please try again later.");
  }
  return fail(502, "The AI service could not answer this question. Please try again later.");
}

Deno.serve(async (req) => {
  const key = Deno.env.get("GROQ_API_KEY")?.trim();
  if (req.method === "HEAD") {
    return new Response(null, { status: key ? 204 : 503, headers: {
      "Cache-Control": "no-store", "X-Tati-Capability": "trip-planner",
    } });
  }
  if (req.method !== "POST") return fail(405, "Use POST.");

  let stage = "authentication";
  let release: (() => Promise<unknown>) | undefined;
  try {
    const origin = Deno.env.get("SUPABASE_URL")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const auth = await fetch(origin + "/auth/v1/user", { headers: {
      apikey: service, Authorization: req.headers.get("Authorization") ?? "",
    } });
    if (!auth.ok) return fail(401, "Sign in to plan a trip.");
    const user = await auth.json();
    const input = await req.json().catch(() => null);
    if (input?.consent !== "share-this-question-with-groq") {
      return fail(403, "Permission is required for this question.");
    }
    const question = input.question;
    if (typeof question !== "string" || !question.trim() || question.length > 3000) {
      return fail(400, "Enter a travel question of up to 3,000 characters.");
    }
    if (!key) {
      console.warn("trip-planner: missing provider credential");
      return fail(503, "The trip planner is currently unavailable. Please try again later.");
    }

    const { request_id, options, diamonds } = input;
    if (typeof request_id !== "string" || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(request_id)
      || !Number.isInteger(options) || !Number.isInteger(diamonds) || input.price_consent !== true) {
      return fail(409, "Open the updated planner and confirm the number of plans and Diamond price.");
    }
    const attempt = crypto.randomUUID();
    const headers = { apikey: service, Authorization: "Bearer " + service, "Content-Type": "application/json" };
    const operation = async (action: string, result?: { id: string; title: string; body: string }[]) => {
      const response = await fetch(origin + "/rest/v1/rpc/planner_operation", {
        method: "POST", headers,
        body: JSON.stringify({ action, person: user.id, request_id, attempt_id: attempt,
          prompt: question.trim(), option_count: options, quoted: diamonds, result: result ?? null }),
      });
      if (!response.ok) throw new Error("Planner storage unavailable");
      return await response.json();
    };

    stage = "reserve";
    const reservation = await operation("begin");
    if (reservation.state === "complete") return Response.json({ answers: reservation.answers });
    if (reservation.state === "insufficient") return fail(402, "You do not have enough Diamonds for these plans.");
    if (reservation.state === "price") return fail(409, "The planner price changed. Reopen the planner to check the current price.");
    if (reservation.state === "busy") return fail(409, "Your plans are being generated. Reopen the planner to see the result.");
    if (reservation.state !== "ready") return fail(409, "This request has changed. Start a new question.");
    release = () => operation("release");
    stage = "rate limit";
    const limit = await fetch(origin + "/rest/v1/rpc/travel_limit", {
      method: "POST",
      headers: { apikey: service, Authorization: "Bearer " + service, "Content-Type": "application/json" },
      body: JSON.stringify({ limit_key: "planner:" + user.id, maximum: 20, seconds: 3600 }),
    });
    if (!limit.ok) {
      console.warn("trip-planner: rate limit service HTTP " + limit.status);
      return fail(503, "Trip planning is currently unavailable. Please try again later.");
    }
    if (await limit.json() !== true) return fail(429, "You have reached the hourly question limit. Try again later.");

    stage = "Groq request";
    const response = await fetch("https://api.groq.com/openai/v1/chat/completions", {
      method: "POST",
      headers: { Authorization: "Bearer " + key, "Content-Type": "application/json" },
      signal: AbortSignal.timeout(90000),
      body: JSON.stringify({
        model: Deno.env.get("GROQ_MODEL")?.trim() || defaultModel,
        response_format: { type: "json_object" },
        messages: [{ role: "system", content: instructions + " Return a JSON object with an options array of exactly " + options + " distinct, complete alternatives. Each alternative has a concise title and a self-contained plain-text body. Each must answer the entire question, including all requested days." }, { role: "user", content: question }],
        max_completion_tokens: 2048 + options * 650,
      }),
    });
    if (!response.ok) return await providerFailure(response);
    stage = "Groq response";
    const text = (await response.json()).choices?.[0]?.message?.content;
    let choices: unknown;
    try { choices = JSON.parse(text).options; } catch { /* A partial response cannot be billed. */ }
    if (!Array.isArray(choices) || choices.length !== options || !choices.every((item) =>
      typeof item?.title === "string" && item.title.trim() && typeof item?.body === "string" && item.body.trim())) {
      return fail(502, "The AI service did not complete every plan. No Diamonds were charged.");
    }
    const answers = choices.map((item) => ({ id: crypto.randomUUID(), title: item.title.trim(), body: item.body.trim() }));
    if (new Set(answers.map((a) => a.body.toLowerCase())).size !== options ||
        new Set(answers.map((a) => a.title.toLowerCase())).size !== options) {
      return fail(502, "The AI service returned duplicate plans. No Diamonds were charged.");
    }
    stage = "settlement";
    const settled = await operation("complete", answers);
    if (settled.state !== "complete") return fail(409, "The request expired. Try again to generate your plans.");
    release = undefined;
    return Response.json({ answers: settled.answers });
  } catch {
    console.warn("trip-planner: request failed during " + stage);
    return fail(503, "Trip planning is currently unavailable. Reopen the planner to check your plans.");
  } finally {
    if (release) await release().catch(() => console.warn("trip-planner: reservation will expire"));
  }
});
