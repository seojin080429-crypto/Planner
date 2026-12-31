-- 지워진 항목(deleted)을 base=0으로 다시 올리면 되살린다(되살리기·전으로 돌아가기 때).
create or replace function public.push(changes jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  c jsonb; r public.items; ok jsonb := '[]'; bad jsonb := '[]';
  k text; i text; b bigint; del boolean;
begin
  if uid is null then raise exception 'not signed in'; end if;
  if jsonb_typeof(changes) <> 'array' or jsonb_array_length(changes) > 500 then raise exception 'bad changes'; end if;
  perform pg_advisory_xact_lock(hashtextextended(uid::text, 0));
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
    elsif r.ver = b or (r.deleted and b = 0 and not del) then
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

