-- Canal de ventas "feria" (decisión de Cami, 7 dic 2026). Es venta minorista:
-- lo minorista pasa a ser conocidos + tienda online + feria (proporción del Plan VEA y resumen de Ventas).
-- Reemplaza la decisión del 23 nov ("no hay canal Feria").

-- 1. Canales permitidos -------------------------------------------------------
alter table public.ventas drop constraint ventas_canal_check;
alter table public.ventas add constraint ventas_canal_check
  check (canal in ('conocidos', 'tienda_online', 'feria', 'mayorista'));

alter table public.objectives drop constraint objectives_canal_ventas_check;
alter table public.objectives add constraint objectives_canal_ventas_check
  check (canal_ventas is null or canal_ventas in ('conocidos', 'tienda_online', 'feria', 'mayorista'));

alter table public.objectives drop constraint objectives_check2;
alter table public.objectives add constraint objectives_proporcion_minorista_check
  check (tipo_medicion <> 'proporcion_ventas' or canal_ventas in ('conocidos', 'tienda_online', 'feria'));

-- 2. Avance de objetivos: la proporción se calcula sobre conocidos + tienda online + feria ----
create or replace function privado.valor_objetivo(p_obj uuid, p_desde date, p_hasta date)
returns numeric
language plpgsql stable set search_path = '' as $$
declare
  o public.objectives;
  v numeric;
begin
  select * into o from public.objectives where id = p_obj;
  if not found then return null; end if;

  case o.tipo_medicion
    when 'tareas' then
      select coalesce(round(100.0 * sum(peso) filter (where estado = 'hecha') / nullif(sum(peso), 0), 1), 0)
      into v from public.task_instances
      where objective_id = o.id and fecha between p_desde and p_hasta and estado <> 'omitida';
    when 'numerico' then
      select coalesce(sum(cantidad), 0) into v from public.objective_aportes
      where objective_id = o.id
        and (created_at at time zone privado.tz())::date between p_desde and p_hasta;
    when 'ventas' then
      select coalesce(sum(monto), 0) into v from public.ventas
      where fecha between p_desde and p_hasta and (o.canal_ventas is null or canal = o.canal_ventas);
    when 'proporcion_ventas' then
      select round(100.0 * sum(monto) filter (where canal = o.canal_ventas)
                   / nullif(sum(monto) filter (where canal in ('conocidos', 'tienda_online', 'feria')), 0), 1)
      into v from public.ventas where fecha between p_desde and p_hasta;
    when 'clientes_mayoristas' then
      select count(distinct lower(trim(cliente))) into v from public.ventas
      where fecha between p_desde and p_hasta and canal = 'mayorista';
    when 'cumplimiento' then
      select c.porcentaje into v from public.cumplimiento(p_desde, p_hasta) c
      where (o.area_id is null and c.tipo = 'equipo') or (c.tipo = 'area' and c.ref_id = o.area_id);
  end case;
  return v;
end;
$$;

-- 3. Resumen de la pantalla Ventas, con la columna feria (cambia lo que devuelve: hay que recrearla) ----
drop function public.resumen_ventas(date, date);
create function public.resumen_ventas(p_desde date, p_hasta date)
returns table (
  total numeric, conocidos numeric, tienda_online numeric, feria numeric, mayorista numeric,
  cantidad int, proporcion_tienda numeric, clientes_mayoristas int
)
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(monto), 0),
         coalesce(sum(monto) filter (where canal = 'conocidos'), 0),
         coalesce(sum(monto) filter (where canal = 'tienda_online'), 0),
         coalesce(sum(monto) filter (where canal = 'feria'), 0),
         coalesce(sum(monto) filter (where canal = 'mayorista'), 0),
         count(*)::int,
         round(100.0 * sum(monto) filter (where canal = 'tienda_online')
               / nullif(sum(monto) filter (where canal in ('conocidos', 'tienda_online', 'feria')), 0), 1),
         count(distinct lower(trim(cliente))) filter (where canal = 'mayorista')::int
  from public.ventas
  where fecha between p_desde and p_hasta and privado.es_equipo()
$$;

revoke execute on function public.resumen_ventas(date, date) from public, anon;
grant execute on function public.resumen_ventas(date, date) to authenticated;
