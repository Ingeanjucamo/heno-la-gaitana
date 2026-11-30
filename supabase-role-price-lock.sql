-- HENO LA GAITANA | Precio de despacho controlado por administrador
-- Ejecutar una sola vez en Supabase SQL Editor sobre el proyecto existente.
-- La función conserva la firma RPC que ya utiliza la aplicación.
create or replace function public.register_unified_sale(
 p_product_id uuid, p_quantity numeric, p_unit_price numeric, p_customer text,
 p_payment_method text, p_receipt_url text, p_sale_date date,
 p_initial_payment numeric default 0, p_installment_count integer default 0,
 p_installment_amount numeric default 0, p_due_date date default null, p_notes text default null
) returns uuid language plpgsql security definer set search_path=public as $$
declare
 v_sale_id uuid;
 v_cost numeric(12,2);
 v_total numeric(12,2);
 v_balance numeric(12,2);
 v_role text;
 v_sale_price numeric(12,2);
begin
 v_role := public.current_app_role();
 if v_role not in ('admin','bodega') then raise exception 'No autorizado para registrar ventas.'; end if;
 if p_quantity<=0 then raise exception 'La cantidad debe ser mayor a cero.'; end if;
 select sale_price into v_sale_price from public.products where id=p_product_id and active=true for share;
 if not found then raise exception 'Producto no encontrado o inactivo.'; end if;
 if v_role='bodega' then p_unit_price := v_sale_price; end if;
 if p_unit_price<=0 then raise exception 'El administrador debe configurar un precio de venta para este producto.'; end if;
 v_total:=p_quantity*p_unit_price;
 if p_payment_method='Crédito' then
   if p_initial_payment<0 or p_initial_payment>v_total then raise exception 'El abono inicial debe estar entre cero y el total.'; end if;
   v_balance:=v_total-p_initial_payment;
   if v_balance>0 and (p_installment_count<1 or p_installment_amount<=0 or p_due_date is null) then raise exception 'Para crédito pendiente indique cuotas, valor de cuota y fecha de vencimiento.'; end if;
 else v_balance:=0; p_initial_payment:=v_total; p_installment_count:=0; p_installment_amount:=0; p_due_date:=null;
 end if;
 select coalesce(cost_unit,0) into v_cost from public.product_costs where product_id=p_product_id;
 insert into public.sales(product_id,quantity,unit_price,unit_cost,customer,payment_method,receipt_url,sale_date,created_by,initial_payment,installment_count,installment_amount,due_date,balance_due,notes)
 values(p_product_id,p_quantity,p_unit_price,coalesce(v_cost,0),coalesce(nullif(trim(p_customer),''),'Cliente ocasional'),p_payment_method,p_receipt_url,p_sale_date,auth.uid(),p_initial_payment,p_installment_count,p_installment_amount,p_due_date,v_balance,p_notes)
 returning id into v_sale_id;
 insert into public.movements(product_id,type,quantity,unit_cost,supplier_or_customer,notes,movement_date,created_by,payment_method,total_amount,receipt_url,sale_id)
 values(p_product_id,'salida',p_quantity,0,coalesce(nullif(trim(p_customer),''),'Cliente ocasional'),coalesce(p_notes,'')||' | Venta #'||v_sale_id,p_sale_date,auth.uid(),p_payment_method,v_total,p_receipt_url,v_sale_id);
 return v_sale_id;
end; $$;
grant execute on function public.register_unified_sale(uuid,numeric,numeric,text,text,text,date,numeric,integer,numeric,date,text) to authenticated;
notify pgrst, 'reload schema';
