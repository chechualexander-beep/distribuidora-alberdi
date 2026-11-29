-- 1.22.0: Campañas. El preventista habilitado para catálogos generales (y el administrador) arma una campaña:
-- un catálogo general + un mensaje + clientes elegidos a mano (con ayudas por día, zona, localidad, cómo le
-- vendemos o "no compra hace N días"). Cada cliente recibe el enlace con una marca propia ("&c=…") para saber
-- quién lo abrió. Mandar desde una campaña cuenta como contacto del día ("Enviado" en Contactar).

create table public.campanias (
  id uuid primary key default gen_random_uuid(),
  nombre text not null check (length(trim(nombre)) between 1 and 60),
  creado_por uuid not null references public.usuarios(id),
  catalogo_general_id uuid references public.catalogos_generales(id) on delete set null,
  mensaje text not null default '' check (length(mensaje) <= 1000),
  created_at timestamptz not null default now(),
  terminada_at timestamptz
);
create index campanias_creador on public.campanias(creado_por, created_at desc);

create table public.campania_clientes (
  campania_id uuid not null references public.campanias(id) on delete cascade,
  cliente_id uuid not null references public.clientes(id) on delete cascade,
  ref text not null unique default substr(replace(gen_random_uuid()::text, '-', ''), 1, 12),
  agregado_at timestamptz not null default now(),
  enviado_at timestamptz,
  enviado_por uuid references public.usuarios(id),
  aperturas integer not null default 0,
  ultima_apertura timestamptz,
  primary key (campania_id, cliente_id)
);
create index campania_clientes_cliente on public.campania_clientes(cliente_id);

alter table public.campanias enable row level security;
alter table public.campania_clientes enable row level security;
revoke all on public.campanias, public.campania_clientes from public, anon, authenticated;

create function public.campania_puede_ver(p_id uuid) returns boolean
language sql stable security definer set search_path=public,pg_temp as $$
  select public.es_personal_activo() and exists(select 1 from public.campanias c
    where c.id = p_id and (public.es_administrador() or c.creado_por = auth.uid()))
$$;

-- Hasta cuándo cuenta: terminada, o el vencimiento del catálogo.
create function public.campania_hasta(c public.campanias) returns timestamptz
language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce(c.terminada_at, (select least(g.vence_at, coalesce(g.revocado_at, g.vence_at))
    from public.catalogos_generales g where g.id = c.catalogo_general_id), c.created_at)
$$;

-- Crear (p_id null) o cambiar. p_catalogo null al cambiar: deja el que tenía. Agregar solo clientes propios
-- (el administrador, cualquiera). Quitar: cualquiera de la campaña.
create function public.campania_guardar(p_id uuid, p_nombre text, p_catalogo uuid, p_mensaje text,
  p_agregar uuid[] default '{}', p_quitar uuid[] default '{}')
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_id uuid := p_id; v_ajenos integer;
begin
  if not public.puede_generar_catalogo_general() then
    raise exception 'No tenés permiso para armar campañas (es el mismo permiso que el de los catálogos generales)';
  end if;
  if p_nombre is null or length(trim(p_nombre)) not between 1 and 60 then raise exception 'Poné un nombre (hasta 60 letras)'; end if;
  if length(coalesce(p_mensaje, '')) > 1000 then raise exception 'El mensaje es muy largo'; end if;
  if p_catalogo is not null and not exists(select 1 from public.catalogos_generales g where g.id = p_catalogo
      and g.revocado_at is null and (public.es_administrador() or g.creado_por = auth.uid())) then
    raise exception 'Ese catálogo general no existe, está revocado o no es tuyo';
  end if;
  select count(*) into v_ajenos from unnest(coalesce(p_agregar, '{}')) a(id)
  where not exists(select 1 from public.clientes c where c.id = a.id and c.activo is true)
     or not public.contactar_puede(a.id);
  if v_ajenos > 0 then raise exception 'Hay clientes que no son tuyos o están inactivos (%)', v_ajenos; end if;
  if v_id is null then
    if p_catalogo is null then raise exception 'Elegí o creá un catálogo general'; end if;
    insert into public.campanias(nombre, creado_por, catalogo_general_id, mensaje)
    values (trim(p_nombre), auth.uid(), p_catalogo, coalesce(p_mensaje, '')) returning id into v_id;
  else
    if not public.campania_puede_ver(v_id) then raise exception 'Esa campaña no es tuya'; end if;
    update public.campanias set nombre = trim(p_nombre), mensaje = coalesce(p_mensaje, ''),
      catalogo_general_id = coalesce(p_catalogo, catalogo_general_id)
    where id = v_id;
    delete from public.campania_clientes where campania_id = v_id and cliente_id = any(coalesce(p_quitar, '{}'));
  end if;
  insert into public.campania_clientes(campania_id, cliente_id)
  select v_id, a.id from unnest(coalesce(p_agregar, '{}')) a(id)
  on conflict do nothing;
  return v_id;
end $$;

create function public.campanias_listar() returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce(jsonb_agg(x order by x->>'orden' desc), '[]'::jsonb) from (
    select jsonb_build_object(
      'id', c.id, 'nombre', c.nombre, 'mensaje', c.mensaje, 'created_at', c.created_at,
      'orden', c.created_at::text,
      'creado_por', c.creado_por, 'creador', trim(u.nombre || ' ' || coalesce(u.apellido, '')),
      'catalogo_id', g.id, 'catalogo', g.nombre, 'token', g.enlace, 'vence_at', g.vence_at,
      'estado', case when c.terminada_at is not null then 'terminada'
                     when g.id is null or g.revocado_at is not null or g.vence_at <= clock_timestamp() then 'vencida'
                     else 'activa' end,
      'total', (select count(*) from public.campania_clientes k where k.campania_id = c.id),
      'enviados', (select count(*) from public.campania_clientes k where k.campania_id = c.id and k.enviado_at is not null),
      'abrieron', (select count(*) from public.campania_clientes k where k.campania_id = c.id and k.aperturas > 0),
      'pidieron', (select count(*) from public.campania_clientes k where k.campania_id = c.id and exists(
        select 1 from public.pedidos p where p.cliente_id = k.cliente_id and p.estado <> 'anulado'
          and p.created_at >= c.created_at and p.created_at <= public.campania_hasta(c)))) as x
    from public.campanias c
    join public.usuarios u on u.id = c.creado_por
    left join public.catalogos_generales g on g.id = c.catalogo_general_id
    where public.es_personal_activo() and (public.es_administrador() or c.creado_por = auth.uid())
      and c.created_at > now() - interval '90 days'
  ) t
$$;

-- Una campaña con sus clientes y lo que pasó con cada uno.
create function public.campania_detalle(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare c public.campanias; v_hoy date := public.contactar_hoy_local(); v_hasta timestamptz;
begin
  if not public.campania_puede_ver(p_id) then raise exception 'Esa campaña no es tuya'; end if;
  select * into c from public.campanias where id = p_id;
  v_hasta := public.campania_hasta(c);
  return (select l.x || jsonb_build_object('clientes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id, 'nombre_comercio', cl.nombre_comercio, 'propietario', cl.propietario, 'telefono', cl.telefono,
        'zona', cl.zona, 'localidad', cl.localidad, 'dia_visita', cl.dia_visita, 'modo_venta', cl.modo_venta,
        'preventista_id', cl.preventista_id, 'ref', k.ref, 'enviado_at', k.enviado_at, 'aperturas', k.aperturas,
        'ultima_apertura', k.ultima_apertura,
        'pidio', exists(select 1 from public.pedidos p where p.cliente_id = cl.id and p.estado <> 'anulado'
          and p.created_at >= c.created_at and p.created_at <= v_hasta),
        'contactado_hoy', exists(select 1 from public.contactos_clientes h where h.cliente_id = cl.id
          and h.fecha = v_hoy and h.estado = 'enviado'),
        'otras', coalesce((select jsonb_agg(o.nombre) from public.campania_clientes ok
          join public.campanias o on o.id = ok.campania_id
          join public.catalogos_generales og on og.id = o.catalogo_general_id
          where ok.cliente_id = cl.id and o.id <> c.id and o.terminada_at is null
            and og.revocado_at is null and og.vence_at > clock_timestamp()), '[]'::jsonb))
        order by k.enviado_at is not null, cl.nombre_comercio)
      from public.campania_clientes k join public.clientes cl on cl.id = k.cliente_id
      where k.campania_id = c.id), '[]'::jsonb))
    from (select e as x from jsonb_array_elements(public.campanias_listar()) e where e->>'id' = p_id::text) l);
end $$;

-- Clientes para agregar (los propios; el administrador, todos), con lo que hace falta para las ayudas.
create function public.campania_candidatos() returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.id, 'nombre_comercio', c.nombre_comercio, 'propietario', c.propietario, 'telefono', c.telefono,
    'zona', c.zona, 'localidad', c.localidad, 'dia_visita', c.dia_visita, 'modo_venta', c.modo_venta,
    'preventista_id', c.preventista_id,
    'ultimo_pedido', (select max(p.created_at) from public.pedidos p where p.cliente_id = c.id and p.estado <> 'anulado'),
    'en_campanias', coalesce((select jsonb_agg(o.nombre) from public.campania_clientes ok
      join public.campanias o on o.id = ok.campania_id
      join public.catalogos_generales og on og.id = o.catalogo_general_id
      where ok.cliente_id = c.id and o.terminada_at is null and og.revocado_at is null
        and og.vence_at > clock_timestamp()), '[]'::jsonb))
    order by c.nombre_comercio), '[]'::jsonb)
  from public.clientes c
  where public.es_personal_activo() and c.activo is true
    and (public.es_administrador() or c.preventista_id = auth.uid())
$$;

-- Se mandó a un cliente: queda en la campaña y como contacto del día.
create function public.campania_enviado(p_id uuid, p_cliente uuid) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_nombre text;
begin
  if not public.campania_puede_ver(p_id) then raise exception 'Esa campaña no es tuya'; end if;
  update public.campania_clientes set enviado_at = now(), enviado_por = auth.uid()
  where campania_id = p_id and cliente_id = p_cliente;
  if not found then raise exception 'Ese cliente no está en la campaña'; end if;
  select nombre into v_nombre from public.campanias where id = p_id;
  insert into public.contactos_clientes(cliente_id, usuario_id, fecha, estado, detalle)
  values (p_cliente, auth.uid(), public.contactar_hoy_local(), 'enviado', left('Campaña: ' || v_nombre, 120))
  on conflict (cliente_id, fecha, estado) do update set detalle = excluded.detalle,
    usuario_id = excluded.usuario_id, created_at = now();
end $$;

create function public.campania_terminar(p_id uuid, p_terminar boolean default true) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.campania_puede_ver(p_id) then raise exception 'Esa campaña no es tuya'; end if;
  update public.campanias set terminada_at = case when p_terminar then now() end where id = p_id;
end $$;

create function public.campania_borrar(p_id uuid) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.campania_puede_ver(p_id) then raise exception 'Esa campaña no es tuya'; end if;
  delete from public.campanias where id = p_id;
end $$;

-- El catálogo general abierto desde el enlace de una campaña ("#general=…&c=…"): cuenta la apertura de ese
-- cliente y devuelve lo mismo que obtener_catalogo_general(p_token).
create function public.obtener_catalogo_general(p_token text, p_ref text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if p_ref ~ '^[a-f0-9]{12}$' and p_token ~ '^[a-f0-9]{64}$' then
    update public.campania_clientes k set aperturas = k.aperturas + 1, ultima_apertura = now()
    from public.campanias c join public.catalogos_generales g on g.id = c.catalogo_general_id
    where k.ref = p_ref and k.campania_id = c.id and c.terminada_at is null
      and g.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex');
  end if;
  return public.obtener_catalogo_general(p_token);
end $$;

do $$
declare f text;
begin
  foreach f in array array['campania_puede_ver(uuid)', 'campania_hasta(public.campanias)',
    'campania_guardar(uuid,text,uuid,text,uuid[],uuid[])', 'campanias_listar()', 'campania_detalle(uuid)',
    'campania_candidatos()', 'campania_enviado(uuid,uuid)', 'campania_terminar(uuid,boolean)',
    'campania_borrar(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
revoke all on function public.obtener_catalogo_general(text, text) from public;
grant execute on function public.obtener_catalogo_general(text, text) to anon, authenticated;
