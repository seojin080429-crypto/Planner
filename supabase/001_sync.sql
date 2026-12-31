-- 플래너 동기화: 항목 하나씩 버전을 붙여 저장한다. 계정마다 자기 줄만 보인다.
create sequence if not exists public.item_seq;

create table public.items (
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  kind       text not null check (kind in ('ev','td','gl','dl','bk','cfg')),
  id         text not null check (id ~ '^[A-Za-z0-9_-]{1,40}$'),
  data       jsonb,
  deleted    boolean not null default false,
  ver        bigint not null default 1,
  seq        bigint not null default nextval('public.item_seq'),
  updated_at timestamptz not null default now(),
  primary key (user_id, kind, id),
  check (deleted or data is not null),
  check (pg_column_size(data) < 20000)
);
create index items_user_seq on public.items (user_id, seq);

alter table public.items enable row level security;
create policy items_own on public.items for select to authenticated using (user_id = (select auth.uid()));
-- 쓰기는 push()로만 한다
revoke all on public.items from anon, authenticated;
grant select on public.items to authenticated;

-- 바뀐 항목들을 한 번에 올린다. base = 이 기기가 알던 버전(새 항목은 0).
-- 서버 버전이 base와 다르면 고치지 않고 서버 쪽 줄을 돌려준다(충돌).
create or replace function public.push(changes jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  c jsonb; r public.items; ok jsonb := '[]'; bad jsonb := '[]';
  k text; i text; b bigint; del boolean;
begin
  if uid is null then raise exception 'not signed in'; end if;
  if jsonb_typeof(changes) <> 'array' or jsonb_array_length(changes) > 500 then raise exception 'bad changes'; end if;
  for c in select * from jsonb_array_elements(changes) loop
    k := c->>'kind'; i := c->>'id'; b := coalesce((c->>'base')::bigint, 0); del := coalesce((c->>'deleted')::boolean, false);
    select * into r from public.items where user_id = uid and kind = k and id = i for update;
    if not found then
      if del then
        ok := ok || jsonb_build_object('kind',k,'id',i,'ver',0,'gone',true);
        continue;
      end if;
      insert into public.items(user_id,kind,id,data) values (uid,k,i,c->'data') returning * into r;
      ok := ok || jsonb_build_object('kind',k,'id',i,'ver',r.ver);
    elsif r.ver = b then
      update public.items set data = case when del then null else c->'data' end, deleted = del,
        ver = r.ver + 1, seq = nextval('public.item_seq'), updated_at = now()
        where user_id = uid and kind = k and id = i returning * into r;
      ok := ok || jsonb_build_object('kind',k,'id',i,'ver',r.ver);
    else
      bad := bad || jsonb_build_object('kind',r.kind,'id',r.id,'data',r.data,'deleted',r.deleted,'ver',r.ver,'seq',r.seq);
    end if;
  end loop;
  return jsonb_build_object('ok',ok,'conflicts',bad,'seq',(select coalesce(max(seq),0) from public.items where user_id = uid));
end $$;
revoke all on function public.push(jsonb) from public, anon;
grant execute on function public.push(jsonb) to authenticated;

-- 애플 캘린더 구독 주소용 비밀 토큰. 계정당 하나, 새로 만들면 옛 주소는 끊긴다.
create table public.feed_tokens (
  user_id uuid primary key references auth.users(id) on delete cascade,
  token text not null unique,
  created_at timestamptz not null default now()
);
alter table public.feed_tokens enable row level security;
revoke all on public.feed_tokens from anon, authenticated;

create or replace function public.feed_token(renew boolean default false)
returns text language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); t text;
begin
  if uid is null then raise exception 'not signed in'; end if;
  select token into t from public.feed_tokens where user_id = uid;
  if t is null or renew then
    t := encode(extensions.gen_random_bytes(24), 'hex');
    insert into public.feed_tokens(user_id, token) values (uid, t)
      on conflict (user_id) do update set token = excluded.token, created_at = now();
  end if;
  return t;
end $$;
revoke all on function public.feed_token(boolean) from public, anon;
grant execute on function public.feed_token(boolean) to authenticated;

create or replace function public.feed_off()
returns void language sql security definer set search_path = '' as $$
  delete from public.feed_tokens where user_id = auth.uid();
$$;
revoke all on function public.feed_off() from public, anon;
grant execute on function public.feed_off() to authenticated;

-- 구독 주소가 부를 때만 쓴다(서버 함수 전용, 앱에서는 못 부름). 일정 제목·날짜·시간만 내보낸다.
create or replace function public.feed_events(tok text)
returns setof jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id',i.id,'t',i.data->>'t','a',i.data->>'a','b',i.data->>'b','all',i.data->'all','s',i.data->'s','e',i.data->'e','v',i.ver)
  from public.feed_tokens f join public.items i on i.user_id = f.user_id
  where length(tok) = 48 and f.token = tok and i.kind = 'ev' and not i.deleted;
$$;
revoke all on function public.feed_events(text) from public, anon, authenticated;
grant execute on function public.feed_events(text) to service_role;

-- 받기도 POST(rpc)로 한다: 서비스 워커가 GET을 저장해 두는 일이 없게
create or replace function public.pull(since bigint)
returns table(kind text, id text, data jsonb, deleted boolean, ver bigint, seq bigint)
language sql stable security invoker set search_path = '' as $$
  select i.kind, i.id, i.data, i.deleted, i.ver, i.seq from public.items i
  where i.user_id = (select auth.uid()) and i.seq > since order by i.seq limit 500;
$$;
revoke all on function public.pull(bigint) from public, anon;
grant execute on function public.pull(bigint) to authenticated;
