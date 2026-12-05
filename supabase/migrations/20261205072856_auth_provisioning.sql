begin;
-- Auth admin creation can insert auth.users before app_metadata is populated.
-- Accounts without a staff profile have no application access. The authenticated
-- staff-admin function completes provisioning with its server-only service key.
create or replace function private.new_profile() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if coalesce(new.raw_app_meta_data->>'staff_role','') not in ('manager','warehouse') then return new;end if;
 insert into public.profiles(id,login,name,role) values(new.id,new.raw_app_meta_data->>'staff_login',coalesce(new.raw_app_meta_data->>'staff_name','Сотрудник'),new.raw_app_meta_data->>'staff_role');
 return new;
end $$;
grant all on public.profiles to service_role;
commit;
