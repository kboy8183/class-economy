-- Keep privileged implementation outside the REST-exposed schema.
alter function public.create_class(text,text) set schema economy_private;
alter function public.economy_action(uuid,text,jsonb,uuid) set schema economy_private;
create function public.create_class(p_name text,p_currency text default '미소') returns uuid language sql security invoker set search_path='' as $body$ select economy_private.create_class(p_name,p_currency); $body$;
create function public.economy_action(p_class uuid,p_action text,p_data jsonb,p_request uuid) returns jsonb language sql security invoker set search_path='' as $body$ select economy_private.economy_action(p_class,p_action,p_data,p_request); $body$;
revoke all on function public.create_class(text,text),public.economy_action(uuid,text,jsonb,uuid) from public,anon;
grant execute on function public.create_class(text,text),public.economy_action(uuid,text,jsonb,uuid) to authenticated;
alter table economy_private.requests enable row level security;
alter table economy_private.payroll enable row level security;
