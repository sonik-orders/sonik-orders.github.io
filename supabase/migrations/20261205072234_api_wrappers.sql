begin;
-- Keep privileged implementations outside exposed schemas. Public RPCs are
-- invoker wrappers; implementations validate the current, active staff role.
grant usage on schema private to authenticated;
alter function public.is_staff() set schema private;
alter function public.create_order(uuid,text,text,text,text,date,jsonb) set schema private;
create function public.create_order(p_request_key uuid,p_destination text,p_purpose text,p_recipient text,p_comment text,p_due_date date,p_lines jsonb) returns bigint language sql security invoker set search_path='' as $$select private.create_order(p_request_key,p_destination,p_purpose,p_recipient,p_comment,p_due_date,p_lines)$$;
alter function public.edit_order(bigint,integer,text,text,text,text,date,jsonb) set schema private;
create function public.edit_order(p_id bigint,p_revision integer,p_destination text,p_purpose text,p_recipient text,p_comment text,p_due_date date,p_lines jsonb) returns void language sql security invoker set search_path='' as $$select private.edit_order(p_id,p_revision,p_destination,p_purpose,p_recipient,p_comment,p_due_date,p_lines)$$;
alter function public.set_pick(bigint,integer,uuid,integer,jsonb,text,boolean) set schema private;
create function public.set_pick(p_id bigint,p_revision integer,p_line_id uuid,p_qty integer,p_breakdown jsonb,p_note text,p_checked boolean default true) returns void language sql security invoker set search_path='' as $$select private.set_pick(p_id,p_revision,p_line_id,p_qty,p_breakdown,p_note,p_checked)$$;
alter function public.set_boxes(bigint,integer,integer) set schema private;
create function public.set_boxes(p_id bigint,p_revision integer,p_boxes integer) returns void language sql security invoker set search_path='' as $$select private.set_boxes(p_id,p_revision,p_boxes)$$;
alter function public.order_action(bigint,integer,text) set schema private;
create function public.order_action(p_id bigint,p_revision integer,p_action text) returns void language sql security invoker set search_path='' as $$select private.order_action(p_id,p_revision,p_action)$$;
alter function public.add_order_comment(bigint,text) set schema private;
create function public.add_order_comment(p_id bigint,p_text text) returns void language sql security invoker set search_path='' as $$select private.add_order_comment(p_id,p_text)$$;
alter function public.integration_status() set schema private;
create function public.integration_status() returns jsonb language sql security invoker set search_path='' as $$select private.integration_status()$$;
alter function public.configure_telegram(text,text,text) set schema private;
create function public.configure_telegram(p_token text,p_chat_id text,p_site_url text) returns void language sql security invoker set search_path='' as $$select private.configure_telegram(p_token,p_chat_id,p_site_url)$$;
alter function public.retry_notifications() set schema private;
create function public.retry_notifications() returns void language sql security invoker set search_path='' as $$select private.retry_notifications()$$;
revoke all on function public.create_order(uuid,text,text,text,text,date,jsonb),public.edit_order(bigint,integer,text,text,text,text,date,jsonb),public.set_pick(bigint,integer,uuid,integer,jsonb,text,boolean),public.set_boxes(bigint,integer,integer),public.order_action(bigint,integer,text),public.add_order_comment(bigint,text),public.integration_status(),public.configure_telegram(text,text,text),public.retry_notifications() from public,anon;
grant execute on function public.create_order(uuid,text,text,text,text,date,jsonb),public.edit_order(bigint,integer,text,text,text,text,date,jsonb),public.set_pick(bigint,integer,uuid,integer,jsonb,text,boolean),public.set_boxes(bigint,integer,integer),public.order_action(bigint,integer,text),public.add_order_comment(bigint,text),public.integration_status(),public.configure_telegram(text,text,text),public.retry_notifications() to authenticated;
commit;
