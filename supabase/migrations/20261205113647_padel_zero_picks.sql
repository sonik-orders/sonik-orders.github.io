create or replace function private.ship_stock() returns trigger language plpgsql security definer set search_path='' as $$
declare l record;p public.products;
begin
 if new.status='handed' and old.status<>'handed' and new.shop='padel' then
  perform private.assert_shop(new.shop);
  if new.carrier='' or (new.carrier<>'pickup' and new.tracking='') then raise exception 'Заполните службу и номер отправления.';end if;
  for l in select product_id,sum(collected_qty)::integer qty from public.order_lines where order_id=new.id group by product_id having sum(collected_qty)>0 order by product_id loop
   select * into p from public.products where id=l.product_id for update;
   if not found then raise exception 'В заказе отсутствует товар справочника.';end if;
   if p.on_hand is null then raise exception 'Сначала внесите начальный остаток: %',p.name;end if;
   if p.on_hand<l.qty then raise exception 'Недостаточно остатка: %. В наличии % туб.',p.name,p.on_hand;end if;
   if l.qty>0 then
    update public.products set on_hand=on_hand-l.qty,revision=revision+1 where id=p.id;
    insert into public.stock_movements(product_id,order_id,kind,before_qty,delta,after_qty,reason,actor) values(p.id,new.id,'shipment',p.on_hand,-l.qty,p.on_hand-l.qty,'Передан заказ №'||new.id,auth.uid());
   end if;
  end loop;
 end if;
 return new;
end $$;