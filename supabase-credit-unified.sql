-- Heno La Gaitana: ventas unificadas POS/Despacho y control de cartera
-- Ejecutar en Supabase SQL Editor después del esquema y de sales-receipts.
alter table public.credit_payments add column if not exists receipt_url text;
alter table public.sales add column if not exists initial_payment numeric(12,2) not null default 0 check (initial_payment >= 0);
alter table public.sales add column if not exists installment_count integer not null default 0 check (installment_count >= 0);
alter table public.sales add column if not exists installment_amount numeric(12,2) not null default 0 check (installment_amount >= 0);
alter table public.sales add column if not exists due_date date;
alter table public.sales add column if not exists balance_due numeric(12,2) not null default 0 check (balance_due >= 0);
alter table public.sales add column if not exists notes text;
alter table public.movements add column if not exists sale_id uuid references public.sales(id);

create table if not exists public.credit_payments (
 id uuid primary key default gen_random_uuid(),
 sale_id uuid not null references public.sales(id) on delete cascade,
 amount numeric(12,2) not null check (amount > 0),
 payment_method text not null default 'Efectivo',
 payment_date date not null default current_date,
 notes text,
 receipt_url text,
 created_by uuid references auth.users(id),
 created_at timestamptz not null default now()
);
alter table public.credit_payments enable row level security;
drop policy if exists "admin read credit payments" on public.credit_payments;
create policy "admin read credit payments" on public.credit_payments for select to authenticated using (public.current_app_role()='admin');
drop policy if exists "admin insert credit payments" on public.credit_payments;
create policy "admin insert credit payments" on public.credit_payments for insert to authenticated with check (public.current_app_role()='admin');

-- RPC transaccional: crea venta y salida de inventario una sola vez.
create or replace function public.register_unified_sale(
 p_product_id uuid, p_quantity numeric, p_unit_price numeric, p_customer text,
 p_payment_method text, p_receipt_url text, p_sale_date date,
 p_initial_payment numeric default 0, p_installment_count integer default 0,
 p_installment_amount numeric default 0, p_due_date date default null, p_notes text default null
) returns uuid language plpgsql security definer set search_path=public as $$
declare v_sale_id uuid; v_cost numeric(12,2); v_total numeric(12,2); v_balance numeric(12,2); v_role text; v_sale_price numeric(12,2);
begin
 v_role := public.current_app_role();
 if v_role not in ('admin','bodega') then raise exception 'No autorizado para registrar ventas.'; end if;
 if p_quantity<=0 then raise exception 'La cantidad debe ser mayor a cero.'; end if;
 -- Bodega nunca define ni modifica el precio: se toma el precio vigente del catálogo,
 -- configurado previamente por el administrador.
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

create or replace function public.register_credit_payment(p_sale_id uuid,p_amount numeric,p_payment_method text,p_payment_date date,p_notes text default null,p_receipt_url text default null)
returns numeric language plpgsql security definer set search_path=public as $$
declare v_balance numeric(12,2);
begin
 if public.current_app_role() <> 'admin' then raise exception 'Solo administrador puede registrar abonos.'; end if;
 if p_amount<=0 then raise exception 'El abono debe ser mayor a cero.'; end if;
 select balance_due into v_balance from public.sales where id=p_sale_id for update;
 if not found then raise exception 'Venta no encontrada.'; end if;
 if p_amount>v_balance then raise exception 'El abono supera el saldo pendiente.'; end if;
 if p_payment_method='Transferencia' and nullif(trim(p_receipt_url),'') is null then raise exception 'Adjunte el comprobante de transferencia.'; end if;
 insert into public.credit_payments(sale_id,amount,payment_method,payment_date,notes,receipt_url,created_by) values(p_sale_id,p_amount,p_payment_method,p_payment_date,p_notes,p_receipt_url,auth.uid());
 update public.sales set balance_due=balance_due-p_amount where id=p_sale_id returning balance_due into v_balance;
 return v_balance;
end; $$;
grant execute on function public.register_credit_payment(uuid,numeric,text,date,text,text) to authenticated;
-- Actualizar caché de funciones API Supabase
notify pgrst, 'reload schema';
