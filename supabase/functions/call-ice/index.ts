Deno.serve(async req => {
  if(req.method!=="POST") return new Response(null,{status:405});
  const origin=Deno.env.get("SUPABASE_URL")!,key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const user=await fetch(origin+"/auth/v1/user",{headers:{apikey:key,Authorization:req.headers.get("Authorization")??""}});
  if(!user.ok) return new Response(null,{status:401});
  const address=Deno.env.get("TATI_TURN_URL"), secret=Deno.env.get("TATI_TURN_SECRET");
  if(!address || !secret) return Response.json([]);
  const id=(await user.json()).id;
  const username=String(Math.floor(Date.now()/1000)+3600)+":"+id;
  const enc=new TextEncoder();
  const signer=await crypto.subtle.importKey("raw",enc.encode(secret),{name:"HMAC",hash:"SHA-1"},false,["sign"]);
  const bytes=new Uint8Array(await crypto.subtle.sign("HMAC",signer,enc.encode(username)));
  return Response.json([{urls:[address],username,credential:btoa(String.fromCharCode(...bytes))}]);
});
