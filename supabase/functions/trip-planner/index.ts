Deno.serve(async req => {
  const fail = (status:number, message:string) => Response.json({message},{status});
  if (req.method === "HEAD") return new Response(null,{status:Deno.env.get("GROQ_API_KEY") ? 204 : 503,headers:{"Cache-Control":"no-store","X-Tati-Capability":"trip-planner"}});
  if (req.method !== "POST") return fail(405,"Use POST.");
  try {
    const origin=Deno.env.get("SUPABASE_URL")!, service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const auth=await fetch(origin+"/auth/v1/user",{headers:{apikey:service,Authorization:req.headers.get("Authorization")??""}});
    if(!auth.ok) return fail(401,"Sign in to plan a trip.");
    const user=await auth.json();
    const {question, consent}=await req.json();
    if(consent !== "share-this-question-with-groq") return fail(403,"Permission is required for this question.");
    if(typeof question !== "string" || !question.trim() || question.length>3000) return fail(400,"Enter a shorter travel question.");
    const key=Deno.env.get("GROQ_API_KEY");
    if(!key) return fail(503,"Trip planning is currently unavailable. Please try again later.");
    const limit=await fetch(origin+"/rest/v1/rpc/travel_limit",{method:"POST",headers:{apikey:service,Authorization:"Bearer "+service,"Content-Type":"application/json"},body:JSON.stringify({limit_key:"planner:"+user.id,maximum:20,seconds:3600})});
    if(!limit.ok || await limit.json()!==true) return fail(429,"Please try again later.");
    const r=await fetch("https://api.groq.com/openai/v1/chat/completions",{method:"POST",headers:{Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify({model:Deno.env.get("GROQ_MODEL")??"llama-3.3-70b-versatile",messages:[{role:"system",content:"You are Tati's travel planner. Give practical English itineraries grouped by day. Ask for missing preferences. Do not invent availability, opening times or bookings."},{role:"user",content:question}],max_tokens:1150})});
    if(!r.ok) return fail(503,"Trip planning is currently unavailable.");
    const text=(await r.json()).choices?.[0]?.message?.content;
    return typeof text==="string"&&text.trim()?Response.json({text}):fail(503,"Please retry your question.");
  } catch { return fail(503,"Trip planning is currently unavailable."); }
});
