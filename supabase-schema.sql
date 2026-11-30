-- ==========================================================
-- HENO LA GAITANA | BASE DE DATOS SUPABASE (SQL)
-- Pegar COMPLETO en Supabase > SQL Editor > New query > Run
-- Esquema para perfiles ADMIN (Libardo) y BODEGA (solo despachos).
-- Ejecutar en proyecto NUEVO / vacío. No re-ejecutar después.
-- ==========================================================

create extension if not exists pgcrypto;

-- 1. Tipos
create type public.app_role as enum ('admin', 'bodega');
create type public.movement_type as enum ('entrada', 'salida');

-- 2. Perfil vinculado a Authentication > Users
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  role public.app_role not null default 'bodega',
  created_at timestamptz not null default now()
);

-- 3. Catálogo visible para operaciones (no incluye costos)
create table public.products (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  unit text not null default 'paca',
  stock numeric(12,2) not null default 0 check (stock >= 0),
  sale_price numeric(12,2) not null default 0 check (sale_price >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

-- 4. Costos separados y confidenciales: solo administrador
create table public.product_costs (
  product_id uuid primary key references public.products(id) on delete cascade,
  cost_unit numeric(12,2) not null default 0 check (cost_unit >= 0),
  updated_at timestamptz not null default now()
);

-- 5. Entradas y despachos
create table public.movements (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id),
  type public.movement_type not null,
  quantity numeric(12,2) not null check (quantity > 0),
  unit_cost numeric(12,2) not null default 0 check (unit_cost >= 0),
  supplier_or_customer text,
  notes text,
  movement_date date not null default current_date,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

-- 6. Ventas POS: solo admin puede registrar/consultar
create table public.sales (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id),
  quantity numeric(12,2) not null check (quantity > 0),
  unit_price numeric(12,2) not null check (unit_price > 0),
  unit_cost numeric(12,2) not null default 0 check (unit_cost >= 0),
  total numeric(12,2) generated always as (quantity * unit_price) stored,
  customer text not null default 'Cliente ocasional',
  payment_method text not null default 'Efectivo',
  sale_date date not null default current_date,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

-- 7. Función de rol del usuario conectado
create or replace function public.current_app_role()
returns public.app_role
language sql stable security definer
set search_path = public
as $$
  select role from public.profiles where id = auth.uid()
$$;

-- 8. Crear perfil automáticamente al crear usuario Auth.
-- El perfil inicia como BODEGA; cambiar el perfil de Libardo a admin manualmente.
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, full_name, role)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', new.email, 'Usuario'),
    'bodega'
  );
  return new;
end;
$$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

-- 9. Actualizar existencias de forma automática en cada movimiento.
-- Entrada incrementa stock; salida lo disminuye. Rechaza stock insuficiente.
create or replace function public.apply_movement_stock()
returns trigger
language plpgsql security definer
set search_path = public
as $$
begin
  if new.type = 'entrada' then
    update public.products
      set stock = stock + new.quantity
      where id = new.product_id;
  else
    update public.products
      set stock = stock - new.quantity
      where id = new.product_id and stock >= new.quantity;

    if not found then
      raise exception 'Stock insuficiente para realizar este despacho.';
    end if;
  end if;
  return new;
end;
$$;

create trigger movements_stock_trigger
before insert on public.movements
for each row execute procedure public.apply_movement_stock();

-- 10. RLS activar
alter table public.profiles enable row level security;
alter table public.products enable row level security;
alter table public.product_costs enable row level security;
alter table public.movements enable row level security;
alter table public.sales enable row level security;

-- 11. Permisos de perfil
create policy "users read own profile"
on public.profiles for select to authenticated
using (id = auth.uid());

-- 12. Catálogo: autenticados consultan; admin crea/actualiza
create policy "authenticated read products"
on public.products for select to authenticated using (true);

create policy "admin insert products"
on public.products for insert to authenticated
with check (public.current_app_role() = 'admin');

create policy "admin update products"
on public.products for update to authenticated
using (public.current_app_role() = 'admin')
with check (public.current_app_role() = 'admin');

create policy "admin delete products"
on public.products for delete to authenticated
using (public.current_app_role() = 'admin');

-- 13. Costos: solo admin
create policy "admin all product costs"
on public.product_costs for all to authenticated
using (public.current_app_role() = 'admin')
with check (public.current_app_role() = 'admin');

-- 14. Movimientos: admin ve todo y registra entradas/salidas.
-- Bodega solo puede registrar salidas; no puede consultar el historial de movimientos.
create policy "admin read movements"
on public.movements for select to authenticated
using (public.current_app_role() = 'admin');

create policy "admin insert movements"
on public.movements for insert to authenticated
with check (public.current_app_role() = 'admin');

create policy "warehouse insert only dispatches"
on public.movements for insert to authenticated
with check (
  public.current_app_role() = 'bodega'
  and type = 'salida'
);

-- 15. Ventas: solo admin tiene acceso
create policy "admin read sales"
on public.sales for select to authenticated
using (public.current_app_role() = 'admin');

create policy "admin insert sales"
on public.sales for insert to authenticated
with check (public.current_app_role() = 'admin');

create policy "admin update sales"
on public.sales for update to authenticated
using (public.current_app_role() = 'admin')
with check (public.current_app_role() = 'admin');

-- 16. Ganancia estimada: vista financiera solo admin
create view public.admin_financials
with (security_invoker = true) as
select
  s.id as sale_id,
  s.sale_date,
  p.name as product_name,
  s.quantity,
  s.unit_price,
  s.unit_cost,
  s.total,
  s.total - (s.quantity * s.unit_cost) as estimated_profit
from public.sales s
join public.products p on p.id = s.product_id;

-- 17. Insertar productos iniciales vacíos (stock 0). Cambiar nombres/precios luego.
-- Catálogo inicial intencionalmente vacío: crear los productos deseados desde el módulo Productos.

-- 18. Grants mínimos para API Supabase
grant usage on schema public to authenticated;
grant select on public.profiles to authenticated;
grant select, insert, update, delete on public.products to authenticated;
grant select, insert, update, delete on public.product_costs to authenticated;
grant select, insert on public.movements to authenticated;
grant select, insert, update on public.sales to authenticated;
grant select on public.admin_financials to authenticated;

-- FIN DEL SQL

-- IMPORTANT: También descontar existencias al crear una venta POS.
create or replace function public.apply_sale_stock()
returns trigger language plpgsql security definer set search_path=public
as $$
begin
  update public.products
    set stock = stock - new.quantity
    where id = new.product_id and stock >= new.quantity;
  if not found then
    raise exception 'Stock insuficiente para esta venta.';
  end if;
  return new;
end;
$$;
create trigger sales_stock_trigger
before insert on public.sales
for each row execute procedure public.apply_sale_stock();
