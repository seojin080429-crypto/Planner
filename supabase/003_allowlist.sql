-- 가입 막기: 여기 적힌 메일만 계정을 만들 수 있다. 앱(API)에서는 이 표를 못 본다.
-- 친구 메일은 이 파일이 아니라 서버에서 직접 넣는다(공개 저장소에 안 올림).
create table public.allowed_emails (email text primary key check (email = lower(email)));
alter table public.allowed_emails enable row level security;
revoke all on public.allowed_emails from anon, authenticated;

create or replace function public.only_allowed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.allowed_emails a where a.email = lower(coalesce(new.email, ''))) then
    raise exception 'sign up is closed';
  end if;
  return new;
end $$;
revoke all on function public.only_allowed() from public, anon, authenticated;

create trigger only_allowed before insert on auth.users
  for each row execute function public.only_allowed();
