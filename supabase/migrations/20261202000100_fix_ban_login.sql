-- Supabase Auth cannot read an infinite date, so a banned hiker's login failed with a server error
-- instead of "banned". Store a date 100 years away. Only that line of the function changes.
begin;

create or replace function public.admin_moderate_user(p_user uuid, p_action text, p_reason text,
                                           p_days integer default null, p_report uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_admin uuid := public.require_admin(); v_id uuid; v_kind text;
begin
  if p_user = v_admin then
    raise exception 'You cannot moderate your own account.' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.profiles p where p.id = p_user) then
    raise exception 'User not found.' using errcode = 'no_data_found';
  end if;
  v_kind := case p_action when 'warn' then 'warning' when 'suspend' then 'suspension'
                          when 'ban' then 'ban' when 'restore' then 'restore' end;
  if v_kind is null then
    raise exception 'Unknown moderation action: %', p_action using errcode = 'invalid_parameter_value';
  end if;
  if v_kind = 'suspension' and (p_days is null or p_days not between 1 and 365) then
    raise exception 'Choose a suspension length of 1 to 365 days.' using errcode = 'invalid_parameter_value';
  end if;
  insert into public.user_sanctions (user_id, kind, reason, ends_at, created_by, related_report_id)
  values (p_user, v_kind, coalesce(nullif(btrim(p_reason), ''), initcap(p_action)),
          case when v_kind = 'suspension' then now() + make_interval(days => p_days) end, v_admin, p_report)
  returning id into v_id;
  if v_kind in ('ban', 'restore') then
    execute 'update auth.users set banned_until = $1 where id = $2'
      using case when v_kind = 'ban' then now() + interval '100 years' end, p_user;
  end if;
  perform public.write_audit('user.' || v_kind, 'user', p_user::text,
    jsonb_build_object('reason', p_reason, 'days', p_days, 'report_id', p_report), v_admin);
  return v_id;
end $$;

update auth.users set banned_until = now() + interval '100 years' where banned_until = 'infinity';

commit;
