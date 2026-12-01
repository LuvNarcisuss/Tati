create function tati_private.email_available_for_registration(candidate_email text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select not exists (
    select 1 from auth.users
    where lower(email) = lower(candidate_email) and deleted_at is null
  );
$$;

revoke all on function tati_private.email_available_for_registration(text) from public, anon, authenticated;
grant usage on schema tati_private to service_role;
grant execute on function tati_private.email_available_for_registration(text) to service_role;

create function public.travel_registration_available(candidate_email text)
returns boolean
language sql stable security invoker
set search_path = ''
as $$
  select tati_private.email_available_for_registration(candidate_email);
$$;

revoke all on function public.travel_registration_available(text) from public, anon, authenticated;
grant execute on function public.travel_registration_available(text) to service_role;
