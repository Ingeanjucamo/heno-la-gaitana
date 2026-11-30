-- Ejecutar en Supabase SQL Editor para habilitar soportes de pago en Heno La Gaitana
alter table public.sales add column if not exists receipt_url text;

-- Crear bucket público para fotos de comprobantes (fotos accesibles por URL)
insert into storage.buckets (id, name, public)
values ('sales-receipts', 'sales-receipts', true)
on conflict (id) do update set public = true;

-- Permitir a usuarios autenticados subir comprobantes a su propia carpeta (uid/)
drop policy if exists "admin upload sales receipts" on storage.objects;
create policy "admin upload sales receipts"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'sales-receipts'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.current_app_role() = 'admin'
);

-- Datos de pago para salidas/ventas registradas desde Bodega o Administración
alter table public.movements add column if not exists payment_method text;
alter table public.movements add column if not exists total_amount numeric(12,2) check (total_amount is null or total_amount >= 0);
alter table public.movements add column if not exists receipt_url text;

-- Bodega y administrador pueden cargar comprobantes dentro de su carpeta de usuario
 drop policy if exists "admin upload sales receipts" on storage.objects;
drop policy if exists "authenticated upload payment receipts" on storage.objects;
create policy "authenticated upload payment receipts"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'sales-receipts'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.current_app_role() in ('admin','bodega')
);
