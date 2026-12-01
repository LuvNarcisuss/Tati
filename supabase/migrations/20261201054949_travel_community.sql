create schema if not exists tati_private;
revoke all on schema tati_private from public;
grant usage on schema tati_private to anon, authenticated;

create table public.travelers (
 id uuid primary key references auth.users on delete cascade,
 name text not null default 'Traveler' check (char_length(name) between 1 and 60),
 bio text not null default '' check (char_length(bio)<=250),
 place text not null default '' check (char_length(place)<=100),
 avatar text, cover text
);
create table public.consents (
 owner uuid references auth.users on delete cascade, revision text not null,
 accepted_at timestamptz not null default now(), primary key(owner,revision)
);
create function tati_private.new_traveler() returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.travelers(id) values(new.id);
 return new;
end $$;
create trigger create_traveler after insert on auth.users for each row execute function tati_private.new_traveler();
create table public.blocks (
 owner uuid references public.travelers on delete cascade, target uuid references public.travelers on delete cascade,
 primary key(owner,target),check(owner<>target)
);
create function tati_private.can_see(person uuid) returns boolean language sql stable security definer set search_path='' as $$
 select not exists(select 1 from public.blocks b where (b.owner=auth.uid() and b.target=person) or (b.owner=person and b.target=auth.uid()))
$$;
create table public.posts (
 id uuid primary key default gen_random_uuid(), owner uuid references public.travelers on delete cascade,
 kind text not null check(kind in ('clip','journal')),
 title text not null check(char_length(title) between 1 and 160), place text not null default '' check(char_length(place)<=100),
 byline text, asset text, files text[] not null default '{}', poster text,
 duration numeric not null default 0 check(duration between 0 and 60.1),
 challenge boolean not null default false, status text not null default 'pending' check(status in ('pending','published','declined')),
 reason text, created_at timestamptz not null default now()
);
create table public.follows(owner uuid references public.travelers on delete cascade, target uuid references public.travelers on delete cascade, primary key(owner,target),check(owner<>target));
create table public.reactions(owner uuid references public.travelers on delete cascade, post uuid references public.posts on delete cascade, kind text check(kind in ('like','save')),primary key(owner,post,kind));
create table public.comments(id uuid primary key default gen_random_uuid(),owner uuid not null references public.travelers on delete cascade,post uuid not null references public.posts on delete cascade,body text not null check(char_length(trim(body)) between 1 and 1000),created_at timestamptz not null default now());
create table public.messages(id uuid primary key,owner uuid not null references public.travelers on delete cascade,recipient uuid not null references public.travelers on delete cascade,body text not null check(char_length(trim(body)) between 1 and 3000),created_at timestamptz not null default now(),check(owner<>recipient));
create table public.reports(id uuid primary key default gen_random_uuid(),owner uuid not null references public.travelers on delete cascade,subject uuid not null,kind text not null check(kind in ('post','traveler','comment')),reason text not null check(char_length(reason) between 1 and 300),created_at timestamptz not null default now());
create table public.plans(id uuid primary key default gen_random_uuid(),owner uuid not null references public.travelers on delete cascade,title text not null,body text not null,created_at timestamptz not null default now());
create table public.checkins(owner uuid references public.travelers on delete cascade,day date not null default (now() at time zone 'UTC')::date,primary key(owner,day));
create table public.wallet_entries(id uuid primary key default gen_random_uuid(),owner uuid not null references public.travelers on delete cascade,delta integer not null,receipt text not null unique,created_at timestamptz not null default now());
create table public.inventory(owner uuid references public.travelers on delete cascade,gift text not null,quantity integer not null check(quantity>=0),primary key(owner,gift));
create table public.activity(id uuid primary key default gen_random_uuid(),owner uuid not null references public.travelers on delete cascade,actor uuid references public.travelers on delete cascade,post uuid references public.posts on delete cascade,kind text not null,body text not null,created_at timestamptz not null default now());
create function tati_private.notify_activity() returns trigger language plpgsql security definer set search_path='' as $$
declare recipient uuid; ref uuid; category text; notice text;
begin
 if tg_table_name='follows' then recipient:=new.target; category:='follow'; notice:='You have a new follower.';
 elsif tg_table_name='comments' then ref:=new.post;category:='comment';notice:='Someone commented on your post.';
 elsif tg_table_name='reactions' then
  if new.kind<>'like' then return new; end if;
  ref:=new.post;category:='like';notice:='Someone liked your post.';
 end if;
 if ref is not null then select owner into recipient from public.posts where id=ref; end if;
 if recipient is not null and recipient<>new.owner then insert into public.activity(owner,actor,post,kind,body) values(recipient,new.owner,ref,category,notice); end if;
 return new;
end $$;
create trigger follow_activity after insert on public.follows for each row execute function tati_private.notify_activity();
create trigger comment_activity after insert on public.comments for each row execute function tati_private.notify_activity();
create trigger like_activity after insert on public.reactions for each row execute function tati_private.notify_activity();
create function tati_private.review_notice() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if old.status is distinct from new.status and new.owner is not null then
 insert into public.activity(owner,post,kind,body) values(new.owner,new.id,'system',case when new.status='published' then 'Your post is published.' when new.status='declined' then 'Your post needs changes.' else 'Your post is in review.' end);
 end if;return new;
end $$;
create trigger review_activity after update of status on public.posts for each row execute function tati_private.review_notice();

do $$ declare t text; begin
 foreach t in array array['travelers','consents','blocks','posts','follows','reactions','comments','messages','reports','plans','checkins','wallet_entries','inventory','activity'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public, anon, authenticated',t);
 end loop;end $$;
grant select on public.travelers,public.posts,public.comments,public.follows to anon,authenticated;
grant update(name,bio,place,avatar,cover) on public.travelers to authenticated;
create policy profile_visibility on public.travelers for select using(tati_private.can_see(id));
create policy edit_my_profile on public.travelers for update to authenticated using(id=auth.uid()) with check(id=auth.uid());
create policy visible_posts on public.posts for select using ((status='published' and tati_private.can_see(owner)) or owner=auth.uid());
grant insert(id,owner,kind,title,place,files,poster,duration,challenge),delete on public.posts to authenticated;
create policy submit_media on public.posts for insert to authenticated with check(owner=auth.uid() and status='pending' and cardinality(files) between 1 and 8 and (select bool_and(split_part(f,'/',1)=auth.uid()::text) from unnest(files) f) and (poster is null or split_part(poster,'/',1)=auth.uid()::text));
create policy remove_own_post on public.posts for delete to authenticated using(owner=auth.uid());
create policy visible_follows on public.follows for select using(tati_private.can_see(owner) and tati_private.can_see(target));
grant insert,delete on public.follows to authenticated;
create policy follow_person on public.follows for insert to authenticated with check(owner=auth.uid() and tati_private.can_see(target));
create policy unfollow_person on public.follows for delete to authenticated using(owner=auth.uid());
create policy visible_comments on public.comments for select using(tati_private.can_see(owner) and exists(select 1 from public.posts p where p.id=post and p.status='published'));
grant insert(id,owner,post,body),delete on public.comments to authenticated;
create policy add_comment on public.comments for insert to authenticated with check(owner=auth.uid() and exists(select 1 from public.posts p where p.id=post and p.status='published'));
create policy delete_comment on public.comments for delete to authenticated using(owner=auth.uid());
grant select,insert,delete on public.reactions to authenticated;
create policy own_reactions on public.reactions for select to authenticated using(owner=auth.uid());
create policy react_to_post on public.reactions for insert to authenticated with check(owner=auth.uid() and exists(select 1 from public.posts p where p.id=post and p.status='published'));
create policy remove_reaction on public.reactions for delete to authenticated using(owner=auth.uid());
grant select,insert,delete on public.blocks to authenticated;
create policy my_blocks on public.blocks to authenticated using(owner=auth.uid()) with check(owner=auth.uid());
create function tati_private.prune_follows() returns trigger language plpgsql security definer set search_path='' as $$
begin delete from public.follows where (owner=new.owner and target=new.target) or (owner=new.target and target=new.owner);return new;end $$;
create trigger prune_follows after insert on public.blocks for each row execute function tati_private.prune_follows();
grant select,insert(id,owner,recipient,body) on public.messages to authenticated;
create policy private_threads on public.messages for select to authenticated using(auth.uid() in (owner,recipient) and tati_private.can_see(case when owner=auth.uid() then recipient else owner end));
create policy send_message on public.messages for insert to authenticated with check(owner=auth.uid() and tati_private.can_see(recipient));
grant insert,select on public.consents,public.plans to authenticated;
grant delete on public.plans to authenticated;
create policy consent_owner on public.consents to authenticated using(owner=auth.uid()) with check(owner=auth.uid());
create policy plan_owner on public.plans to authenticated using(owner=auth.uid()) with check(owner=auth.uid());
grant insert(owner,subject,kind,reason) on public.reports to authenticated;
create policy submit_report on public.reports for insert to authenticated with check(owner=auth.uid());
grant select,insert(owner) on public.checkins to authenticated;
create policy checkin_owner on public.checkins to authenticated using(owner=auth.uid()) with check(owner=auth.uid());
grant select on public.inventory,public.wallet_entries,public.activity to authenticated;
grant delete on public.activity to authenticated;
create policy my_inventory on public.inventory for select to authenticated using(owner=auth.uid());
create policy my_ledger on public.wallet_entries for select to authenticated using(owner=auth.uid());
create policy my_activity on public.activity to authenticated using(owner=auth.uid() and tati_private.can_see(actor));
create index on public.posts(status,created_at desc);
create index on public.comments(post,created_at);
create index on public.messages(recipient,created_at);
create index on public.messages(owner,created_at);
create index on public.activity(owner,created_at);
create index on public.blocks(target);
create index on public.follows(target);
alter publication supabase_realtime add table public.messages,public.activity;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('travel-media','travel-media',false,52428800,array['image/jpeg','video/mp4','video/quicktime']);
create policy upload_own_travel_media on storage.objects for insert to authenticated with check(bucket_id='travel-media' and (storage.foldername(name))[1]=auth.uid()::text);
create policy view_travel_media on storage.objects for select to anon,authenticated using(bucket_id='travel-media' and (
 (storage.foldername(name))[1]=auth.uid()::text or exists(select 1 from public.posts p where p.status='published' and (storage.objects.name=any(p.files) or storage.objects.name=p.poster)) or exists(select 1 from public.travelers p where storage.objects.name in(p.avatar,p.cover))));
revoke all on all functions in schema tati_private from public;
grant execute on function tati_private.can_see(uuid) to anon,authenticated;
alter table public.travelers add constraint own_profile_files check((avatar is null or split_part(avatar,'/',1)=id::text) and (cover is null or split_part(cover,'/',1)=id::text));
insert into public.posts(kind,title,place,byline,asset,duration,status,challenge) values
('clip','An afternoon by the Seine','Paris','Zenia Diamond','seine-summer-style',3.583,'published',true),
('clip','Looking down on a London market','London','Stephen Girling','london-market',12,'published',false),
('clip','Crossing the city at street level','New York','Caleb Oquendo','manhattan-crossing',12,'published',false),
('clip','A walk with a camera on the bridge','New York','Taryn Elliott','bridge-walk',7.44,'published',true);
