-- HENO LA GAITANA | LIMPIEZA TOTAL DE REGISTROS DE PRUEBA
-- ATENCION: BORRA PERMANENTEMENTE todas las ventas, abonos, movimientos,
-- costos y productos del catálogo. Conserva usuarios/perfiles y configuración.
-- Ejecutar solo si realmente desea dejar Supabase completamente limpio.

begin;
delete from public.credit_payments;
delete from public.sales;
delete from public.movements;
delete from public.product_costs;
delete from public.products;
commit;

notify pgrst, 'reload schema';
