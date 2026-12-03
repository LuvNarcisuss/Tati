create or replace function tati_private.new_traveler() returns trigger
language plpgsql security definer set search_path = '' as $$
declare revision text := new.raw_user_meta_data->>'accepted_revision';
begin
  insert into public.travelers(id) values(new.id);
  if revision in ('tati-2026-12-01','tati-2026-12-02') then
    insert into public.consents(owner,revision) values(new.id,revision);
  end if;
  return new;
end $$;
