-- Catálogo web: ofertas, nombre editable, borrar catálogos generales viejos, aperturas y "Lo que comprás siempre".
-- * Oferta = un producto que en ese catálogo sale más barato que la lista base (las excepciones en "promo" sobre
--   "normal" o "interior"). El catálogo devuelve precio_antes (el de la base) y la web lo muestra tachado.
--   En el catálogo general se puede apagar (mostrar_precio_antes); en el del cliente se muestra siempre.
-- * Catálogo general: nombre y "precio de antes" editables; borrar los vencidos o revocados (de a uno o todos);
--   cuenta cuántas veces se abrió y cuándo fue la última.
-- * Catálogo del cliente: lo que más llevó en los últimos 60 días (habituales) y su último pedido entregado.

alter table public.catalogos_generales
 add column mostrar_precio_antes boolean not null default true,
 add column aperturas integer not null default 0,
 add column ultima_apertura timestamptz;

-- Productos de un catálogo general con el precio final y el de la lista base.
drop function public.obtener_catalogo_general(text);
drop function public.catalogo_general_productos(uuid);
create function public.catalogo_general_productos(p_catalogo uuid)
returns table(id uuid, codigo text, nombre text, descripcion text, categoria text, precio numeric, foto_path text,
 precio_base numeric)
language sql stable security definer set search_path=public,pg_temp as $$
 select p.id, p.codigo, p.nombre, p.descripcion, p.categoria,
   case r.tipo when 'normal' then p.precio_normal when 'promo' then p.precio_promo else p.precio_interior end,
   p.foto_path,
   case c.base when 'normal' then p.precio_normal when 'promo' then p.precio_promo else p.precio_interior end
 from public.productos p join public.catalogos_generales c on c.id = p_catalogo
 cross join lateral (select coalesce(c.productos->>p.id::text, c.categorias->>lower(trim(p.categoria)), c.base) tipo) r
 where p.activo is true and p.visible_preventistas is true
 order by p.nombre, p.id
$$;
revoke all on function public.catalogo_general_productos(uuid) from public, anon, authenticated;

-- Pública (enlace). Cuenta la apertura. Deja de funcionar si se revoca, vence o su creador pierde el permiso.
create function public.obtener_catalogo_general(p_token text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare v public.catalogos_generales; v_vendedor text; v_productos jsonb;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then raise exception 'Enlace inválido o desactivado'; end if;
  select * into v from public.catalogos_generales
  where token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') and revocado_at is null;
  if not found or not public.puede_generar_catalogo_general(v.creado_por) then
    raise exception 'Enlace inválido o desactivado'; end if;
  if v.vence_at <= clock_timestamp() then
    raise sqlstate 'PT410' using message = 'Este catálogo venció. Pedile uno nuevo a tu preventista.'; end if;
  update public.catalogos_generales set aperturas = aperturas + 1, ultima_apertura = clock_timestamp()
  where id = v.id;
  select trim(nombre || ' ' || coalesce(apellido, '')) into v_vendedor from public.usuarios where id = v.creado_por;
  select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'codigo', g.codigo, 'nombre', g.nombre,
    'descripcion', g.descripcion, 'categoria', g.categoria, 'precio', g.precio, 'foto_path', g.foto_path,
    'precio_antes', case when v.mostrar_precio_antes and g.precio_base > g.precio then g.precio_base end)
    order by g.nombre, g.id), '[]') into v_productos
  from public.catalogo_general_productos(v.id) g
  where g.precio > 0 and g.precio::text not in ('NaN', 'Infinity', '-Infinity');
  return jsonb_build_object('nombre', v.nombre, 'vendedor', v_vendedor, 'whatsapp', v.whatsapp,
    'vence_at', v.vence_at, 'productos', v_productos);
end $$;
revoke all on function public.obtener_catalogo_general(text) from public;
grant execute on function public.obtener_catalogo_general(text) to anon, authenticated;

drop function public.crear_catalogo_general(text, text, jsonb, jsonb, text);
create function public.crear_catalogo_general(
  p_nombre text, p_base text, p_categorias jsonb, p_productos jsonb, p_whatsapp text,
  p_mostrar_precio_antes boolean default true
) returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_token text; v_id uuid; v_vence timestamptz;
begin
  if not public.puede_generar_catalogo_general() then
    raise exception 'No tenés permiso para generar catálogos generales. Pedíselo al administrador'; end if;
  if p_nombre is null or length(trim(p_nombre)) not between 1 and 60 then raise exception 'Nombre inválido (hasta 60 letras)'; end if;
  if p_base is null or p_base not in ('normal','promo','interior') then raise exception 'Lista base inválida'; end if;
  if p_whatsapp is null or p_whatsapp !~ '^[1-9][0-9]{7,14}$' then raise exception 'Número de WhatsApp inválido'; end if;
  if p_categorias is null or p_productos is null
     or jsonb_typeof(p_categorias) <> 'object' or jsonb_typeof(p_productos) <> 'object' then
    raise exception 'Configuración inválida'; end if;
  if exists (select 1 from jsonb_each_text(p_categorias) where value not in ('normal','promo','interior') or trim(key) = '' or key <> lower(trim(key)))
     or exists (select 1 from jsonb_each_text(p_productos) e where value not in ('normal','promo','interior')
       or not exists(select 1 from public.productos p where p.id::text = e.key)) then
    raise exception 'Excepciones inválidas'; end if;
  if (select count(*) from public.catalogos_generales where creado_por = auth.uid() and created_at > now() - interval '1 day') >= 20 then
    raise exception 'Generaste demasiados catálogos hoy. Revocá o reutilizá uno existente'; end if;
  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  v_vence := clock_timestamp() + interval '7 days';
  insert into public.catalogos_generales(nombre, base, categorias, productos, whatsapp, token_hash, creado_por, vence_at,
   mostrar_precio_antes)
  values (trim(p_nombre), p_base, p_categorias, p_productos, p_whatsapp,
    encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), auth.uid(), v_vence, coalesce(p_mostrar_precio_antes, true))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'token', v_token, 'vence_at', v_vence);
end $$;
revoke all on function public.crear_catalogo_general(text, text, jsonb, jsonb, text, boolean) from public, anon, authenticated;
grant execute on function public.crear_catalogo_general(text, text, jsonb, jsonb, text, boolean) to authenticated;

-- Cambiar el nombre y si muestra el precio de antes (no cambia el enlace ni los precios).
create function public.editar_catalogo_general(p_id uuid, p_nombre text, p_mostrar_precio_antes boolean)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.es_personal_activo() then raise exception 'Sin permiso'; end if;
  if p_nombre is null or length(trim(p_nombre)) not between 1 and 60 then raise exception 'Nombre inválido (hasta 60 letras)'; end if;
  update public.catalogos_generales set nombre = trim(p_nombre),
   mostrar_precio_antes = coalesce(p_mostrar_precio_antes, mostrar_precio_antes)
  where id = p_id and (creado_por = auth.uid() or public.es_administrador());
  if not found then raise exception 'Catálogo inexistente o sin permiso'; end if;
end $$;

-- Borrar catálogos que ya no funcionan (vencidos o revocados). p_id null = todos los propios (o todos, el
-- administrador). Devuelve cuántos se borraron. Los activos primero se revocan.
create function public.borrar_catalogos_generales(p_id uuid default null) returns integer
language plpgsql security definer set search_path=public,pg_temp as $$
declare n integer;
begin
  if not public.es_personal_activo() then raise exception 'Sin permiso'; end if;
  if p_id is not null and exists (select 1 from public.catalogos_generales c where c.id = p_id
     and c.revocado_at is null and c.vence_at > clock_timestamp()) then
    raise exception 'Ese catálogo está activo: revocalo primero'; end if;
  delete from public.catalogos_generales c
  where (p_id is null or c.id = p_id)
    and (c.revocado_at is not null or c.vence_at <= clock_timestamp())
    and (c.creado_por = auth.uid() or public.es_administrador());
  get diagnostics n = row_count;
  if p_id is not null and n = 0 then raise exception 'Catálogo inexistente o sin permiso'; end if;
  return n;
end $$;

drop function public.listar_catalogos_generales();
create function public.listar_catalogos_generales() returns table(
  id uuid, nombre text, base text, categorias jsonb, productos jsonb, whatsapp text,
  creado_por uuid, creador text, created_at timestamptz, vence_at timestamptz,
  revocado_at timestamptz, estado text, mostrar_precio_antes boolean, aperturas integer,
  ultima_apertura timestamptz, ofertas integer)
language sql stable security definer set search_path=public,pg_temp as $$
  select c.id, c.nombre, c.base, c.categorias, c.productos, c.whatsapp, c.creado_por,
    trim(u.nombre || ' ' || coalesce(u.apellido, '')), c.created_at, c.vence_at, c.revocado_at,
    case when c.revocado_at is not null then 'revocado'
         when c.vence_at <= clock_timestamp() then 'vencido'
         when not public.puede_generar_catalogo_general(c.creado_por) then 'sin_permiso'
         else 'activo' end,
    c.mostrar_precio_antes, c.aperturas, c.ultima_apertura,
    (select count(*)::integer from public.catalogo_general_productos(c.id) g where g.precio > 0 and g.precio < g.precio_base)
  from public.catalogos_generales c join public.usuarios u on u.id = c.creado_por
  where public.es_personal_activo() and (public.es_administrador() or c.creado_por = auth.uid())
    and c.created_at > now() - interval '60 days'
  order by c.created_at desc
$$;

-- Catálogo del cliente: precio de antes (lista base del cliente), lo que más llevó en 60 días y su último pedido.
create or replace function public.obtener_catalogo_cliente(p_token text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_cliente uuid; v_nombre text; v_productos jsonb; v_vence timestamptz; v_base text; v_habituales jsonb;
 v_ultimo jsonb := '[]'::jsonb; v_ultimo_id uuid; v_ultimo_fecha timestamptz;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then raise exception 'Enlace inválido o desactivado'; end if;
  select c.cliente_id, cl.nombre_comercio, c.vence_at, c.base into v_cliente, v_nombre, v_vence, v_base
  from public.catalogos_clientes c join public.clientes cl on cl.id = c.cliente_id
  join public.usuarios u on u.id = c.responsable_id and u.activo is true and u.rol = 'administrador'
  where c.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') and c.activo and cl.activo is true;
  if not found then raise exception 'Enlace inválido o desactivado'; end if;
  if v_vence <= clock_timestamp() then raise sqlstate 'PT410' using message='Este enlace venció. Pedile a la distribuidora un nuevo enlace para hacer tu pedido.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', cp.id, 'codigo', cp.codigo, 'nombre', cp.nombre,
    'descripcion', cp.descripcion, 'categoria', cp.categoria, 'precio', cp.precio, 'foto_path', p.foto_path,
    'precio_antes', case when b.precio_base > cp.precio then b.precio_base end) order by cp.nombre, cp.id), '[]')
  into v_productos
  from public.catalogo_productos_internos(v_cliente) cp
  join public.productos p on p.id = cp.id
  cross join lateral (select case v_base when 'normal' then p.precio_normal when 'promo' then p.precio_promo
   else p.precio_interior end precio_base) b
  where cp.precio > 0 and cp.precio::text not in ('NaN', 'Infinity', '-Infinity');
  -- Lo que más llevó en los últimos 60 días (entregado), solo lo que está en el catálogo.
  select coalesce(jsonb_agg(jsonb_build_object('id', h.pid, 'cantidad', h.q) order by h.q desc, h.ultima desc), '[]')
  into v_habituales
  from (select d.producto_id::text pid, sum(d.cantidad_entregada) q, max(p.created_at) ultima
   from public.pedidos p join public.pedido_detalles d on d.pedido_id = p.id
   where p.cliente_id = v_cliente and p.estado not in ('cancelado', 'anulado')
    and p.resultado_entrega in ('entregado', 'parcial') and coalesce(d.cantidad_entregada, 0) > 0
    and coalesce(p.fecha_finalizacion, p.created_at) >= now() - interval '60 days'
    and v_productos @> jsonb_build_array(jsonb_build_object('id', d.producto_id::text))
   group by d.producto_id order by sum(d.cantidad_entregada) desc limit 12) h;
  -- El último pedido entregado.
  select p.id, coalesce(p.fecha_finalizacion, p.created_at) into v_ultimo_id, v_ultimo_fecha
  from public.pedidos p
  where p.cliente_id = v_cliente and p.estado not in ('cancelado', 'anulado')
   and p.resultado_entrega in ('entregado', 'parcial')
  order by coalesce(p.fecha_finalizacion, p.created_at) desc limit 1;
  if v_ultimo_id is not null then
   select coalesce(jsonb_agg(jsonb_build_object('id', d.producto_id::text, 'cantidad', d.cantidad_entregada)), '[]')
   into v_ultimo from public.pedido_detalles d
   where d.pedido_id = v_ultimo_id and coalesce(d.cantidad_entregada, 0) > 0
    and v_productos @> jsonb_build_array(jsonb_build_object('id', d.producto_id::text));
  end if;
  return jsonb_build_object('nombre_comercio', v_nombre, 'productos', v_productos, 'vence_at', v_vence,
   'habituales', v_habituales, 'ultimo_pedido', v_ultimo, 'ultimo_pedido_fecha', v_ultimo_fecha);
end $$;

revoke all on function public.editar_catalogo_general(uuid, text, boolean), public.borrar_catalogos_generales(uuid),
 public.listar_catalogos_generales() from public, anon, authenticated;
grant execute on function public.editar_catalogo_general(uuid, text, boolean), public.borrar_catalogos_generales(uuid),
 public.listar_catalogos_generales() to authenticated;
revoke all on function public.obtener_catalogo_cliente(text) from public;
grant execute on function public.obtener_catalogo_cliente(text) to anon, authenticated;
