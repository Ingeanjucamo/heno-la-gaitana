# Heno La Gaitana — ventas unificadas y cartera

## Lógica de operación
- POS y Salidas/Despachos llaman al mismo RPC transaccional `register_unified_sale`.
- Cada venta crea exactamente un registro en `sales` y un movimiento `salida` ligado por `sale_id`.
- El movimiento es el que descuenta inventario, de modo que no se duplica la reducción de stock.
- Las ventas a crédito guardan abono inicial, cantidad/valor de cuotas, fecha de vencimiento y saldo pendiente.
- Libardo (admin) puede consultar Cuentas por cobrar y registrar abonos. Un abono actualiza el saldo, sin registrar otra venta ni tocar inventario.
- Bodega puede hacer registro de venta/despacho, según el permiso del RPC; no accede a la cartera financiera.

## Instalación
1. Extrae el ZIP en la carpeta del proyecto.
2. Crea un archivo `.env` local a partir de `.env.example` y configura `VITE_SUPABASE_URL` y `VITE_SUPABASE_ANON_KEY`. No subas `.env` a GitHub; en Vercel configura esas mismas variables en Project Settings → Environment Variables.
3. En Supabase SQL Editor ejecuta, en este orden:
   - `supabase-sales-receipts.sql` (si aún no se había ejecutado; crea columnas/bucket para comprobantes)
   - `supabase-credit-unified.sql` (migración nueva para ventas unificadas, créditos y abonos)
4. En la terminal de proyecto ejecuta `npm install` y `npm run dev`.
5. Prueba con Libardo: venta POS al contado y venta crédito, luego registra abono desde Cuentas por cobrar.
6. Prueba con Bodega: registrar salida/venta y confirmar que stock disminuye una sola vez.

## Nota
El RPC usa la función trigger existente de `movements` para descontar stock. La migración se ejecuta en Supabase (no se aplica automáticamente desde el ZIP). La compilación local no se pudo validar en este entorno porque la instalación de dependencias agotó el tiempo disponible.


## Actualización: moneda COP, comprobantes de abonos y catálogo vacío

- Los importes en la interfaz se presentan en COP con separador de miles (por ejemplo, `$ 1.000` y `$ 100.000`).
- Al registrar un abono por **Transferencia**, se exige cargar la imagen del comprobante; el enlace queda asociado al registro del abono.
- El SQL inicial ya no crea productos de muestra. El catálogo comienza vacío.
- `supabase-clean-test-data.sql` es una limpieza destructiva opcional para borrar transacciones y productos de pruebas, conservando perfiles y usuarios. Ejecutarlo en Supabase SQL Editor únicamente si desea vaciar los datos actuales.
- Para aplicar el cambio de comprobante de abonos a una base existente, ejecutar `supabase-credit-unified.sql` en Supabase SQL Editor.
