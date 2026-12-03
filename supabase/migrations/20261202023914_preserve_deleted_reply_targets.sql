-- Retain the reply marker when the foreign key clears a deleted parent.
alter table public.comments add column was_reply boolean not null default false;
update public.comments set was_reply = true where parent_id is not null;
create or replace function tati_private.check_reply_parent() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  new.was_reply := new.parent_id is not null;
  if new.was_reply and not exists (
    select 1 from public.comments c where c.id = new.parent_id and c.post = new.post
  ) then raise exception 'The original comment is unavailable.'; end if;
  return new;
end $$;
