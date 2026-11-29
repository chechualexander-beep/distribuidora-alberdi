-- 1.21.0: Contactar clientes. Lista del día (visitás hoy / avisar hoy a los de venta directa que visitás mañana),
-- envío a un grupo (zona o día) con catálogo general o el propio de cada cliente, y mensajes guardados.
-- WhatsApp no permite enviar en tanda desde un teléfono común: la app abre cada chat con el mensaje escrito.

-- 1. Cómo le vendemos a cada cliente. "mixta": venta directa y a veces también preventa.
alter table public.clientes add column modo_venta text not null default 'preventa'
  constraint clientes_modo_venta_check check (modo_venta in ('preventa','venta_directa','mixta'));
comment on column public.clientes.modo_venta is
  'preventa | venta_directa (se le vende del vehículo, sin pedido previo) | mixta. A los de venta directa y mixta se les avisa el día anterior a la visita.';

-- Primer llenado: lo que compró en los últimos 60 días (sin compras: queda preventa).
-- Sin usuario (es la migración): se apagan un momento la protección y el historial de cambios del cliente.
alter table public.clientes disable trigger proteger_campos_cliente;
alter table public.clientes disable trigger auditar_cambio_cliente;
with ops as (
  select cliente_id,
    count(*) filter (where tipo_operacion = 'venta_directa') as vd,
    count(*) filter (where tipo_operacion <> 'venta_directa') as pv
  from public.pedidos
  where estado <> 'anulado' and created_at > now() - interval '60 days' and origen <> 'especial'
  group by cliente_id
)
update public.clientes c set modo_venta = case when o.pv = 0 then 'venta_directa' else 'mixta' end
from ops o where o.cliente_id = c.id and o.vd > 0;
alter table public.clientes enable trigger proteger_campos_cliente;
alter table public.clientes enable trigger auditar_cambio_cliente;

-- El preventista también puede cambiarlo (como el día de visita).
create or replace function public.proteger_campos_cliente() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if not public.es_personal_activo() then raise exception 'Personal inactivo o sin autorización'; end if;
 if not public.es_administrador() and
   (to_jsonb(new)-array['nombre_comercio','direccion','propietario','telefono','localidad','zona','dia_visita','modo_venta','observaciones','latitud','longitud','ubicacion_actualizada_at'])
   is distinct from
   (to_jsonb(old)-array['nombre_comercio','direccion','propietario','telefono','localidad','zona','dia_visita','modo_venta','observaciones','latitud','longitud','ubicacion_actualizada_at'])
 then raise exception 'Solo administración puede cambiar la asignación o los datos internos del cliente'; end if;
 return new;
end $$;

-- 2. Enlaces guardados para poder volver a mandarlos desde cualquier aparato (antes quedaban solo en el que
-- los creó). La búsqueda pública sigue siendo por el hash; el enlace solo lo leen las funciones de abajo.
alter table public.catalogos_generales add column enlace text;
alter table public.catalogos_clientes add column enlace text;
-- catalogos_clientes ya lo lee solo el administrador (política catalogos_admin).

create or replace function public.crear_catalogo_general(p_nombre text, p_base text, p_categorias jsonb, p_productos jsonb, p_whatsapp text, p_mostrar_precio_antes boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
   mostrar_precio_antes, enlace)
  values (trim(p_nombre), p_base, p_categorias, p_productos, p_whatsapp,
    encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), auth.uid(), v_vence, coalesce(p_mostrar_precio_antes, true), v_token)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'token', v_token, 'vence_at', v_vence);
end $function$;

create or replace function public.configurar_catalogo_cliente_v2(p_cliente_id uuid, p_base text, p_categorias jsonb, p_productos jsonb, p_renovar boolean, p_activo boolean, p_preventista_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
declare v_token text;
begin
  perform public.stock_exigir_operativo();
  v_token := public.stock_base_configurar_catalogo_cliente_v2(p_cliente_id,p_base,p_categorias,p_productos,p_renovar,p_activo,p_preventista_id);
  if v_token is not null then
    update public.catalogos_clientes set enlace = v_token where cliente_id = p_cliente_id;
  end if;
  return v_token;
end $function$;

-- 3. Mensajes guardados. Sin creador: los que vienen con la app (los ven todos y no se borran).
create table public.mensajes_plantillas (
  id uuid primary key default gen_random_uuid(),
  nombre text not null check (length(trim(nombre)) between 1 and 40),
  texto text not null check (length(trim(texto)) between 1 and 1000),
  creado_por uuid references public.usuarios(id),
  compartida boolean not null default false,
  orden integer not null default 100,
  created_at timestamptz not null default now()
);
alter table public.mensajes_plantillas enable row level security;
revoke all on public.mensajes_plantillas from public, anon, authenticated;
insert into public.mensajes_plantillas(nombre, texto, compartida, orden) values
 ('Aviso de visita', 'Hola {nombre}! {cuando} pasamos por {zona}. Te dejo el catálogo con los precios de esta semana: {enlace}' || chr(10) || 'Si querés, armá tu pedido y te lo llevamos.', true, 1),
 ('Ofertas', 'Hola {nombre}! Esta semana tenemos ofertas. Mirá el catálogo: {enlace}', true, 2),
 ('Hace mucho que no pide', 'Hola {nombre}, ¿cómo andás? Hace unos días que no te vemos. Te paso el catálogo actualizado: {enlace}' || chr(10) || 'Cualquier cosa avisame.', true, 3);

create function public.mensajes_listar() returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'nombre', m.nombre, 'texto', m.texto,
    'compartida', m.compartida, 'de_la_app', m.creado_por is null,
    'mia', m.creado_por = auth.uid(),
    'puede_borrar', m.creado_por = auth.uid() or (m.creado_por is not null and public.es_administrador()))
    order by m.orden, m.created_at), '[]'::jsonb)
  from public.mensajes_plantillas m
  where public.es_personal_activo() and (m.creado_por is null or m.compartida or m.creado_por = auth.uid())
$$;

-- p_id null: nuevo. Compartida: la ven todos (solo el administrador puede compartir).
create function public.mensaje_guardar(p_id uuid, p_nombre text, p_texto text, p_compartida boolean default false)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_id uuid;
begin
  if not public.es_personal_activo() then raise exception 'Personal inactivo o sin autorización'; end if;
  if p_nombre is null or length(trim(p_nombre)) not between 1 and 40 then raise exception 'Poné un nombre corto (hasta 40 letras)'; end if;
  if p_texto is null or length(trim(p_texto)) not between 1 and 1000 then raise exception 'El mensaje está vacío o es muy largo'; end if;
  if p_id is null then
    insert into public.mensajes_plantillas(nombre, texto, creado_por, compartida)
    values (trim(p_nombre), trim(p_texto), auth.uid(), coalesce(p_compartida, false) and public.es_administrador())
    returning id into v_id;
  else
    update public.mensajes_plantillas set nombre = trim(p_nombre), texto = trim(p_texto),
      compartida = coalesce(p_compartida, false) and public.es_administrador()
    where id = p_id and (creado_por = auth.uid() or (creado_por is not null and public.es_administrador()))
    returning id into v_id;
    if v_id is null then raise exception 'Ese mensaje no se puede cambiar (es de la app o de otra persona)'; end if;
  end if;
  return v_id;
end $$;

create function public.mensaje_borrar(p_id uuid) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.es_personal_activo() then raise exception 'Personal inactivo o sin autorización'; end if;
  delete from public.mensajes_plantillas
  where id = p_id and (creado_por = auth.uid() or (creado_por is not null and public.es_administrador()));
  if not found then raise exception 'Ese mensaje no se puede borrar'; end if;
end $$;

-- 4. Lo que se hizo con cada cliente cada día (enviado, respondió, visitado).
create table public.contactos_clientes (
  id bigint generated always as identity primary key,
  cliente_id uuid not null references public.clientes(id) on delete cascade,
  usuario_id uuid not null references public.usuarios(id),
  fecha date not null,
  estado text not null check (estado in ('enviado','respondio','visitado')),
  detalle text check (detalle is null or length(detalle) <= 120),
  created_at timestamptz not null default now(),
  unique (cliente_id, fecha, estado)
);
create index contactos_clientes_fecha on public.contactos_clientes(fecha, cliente_id);
alter table public.contactos_clientes enable row level security;
revoke all on public.contactos_clientes from public, anon, authenticated;

create function public.contactar_hoy_local() returns date
language sql stable set search_path=public,pg_temp as $$
  select (now() at time zone 'America/Argentina/Buenos_Aires')::date
$$;

-- ¿Puede este usuario contactar a este cliente? (administrador: todos; preventista: los suyos)
create function public.contactar_puede(p_cliente uuid) returns boolean
language sql stable security definer set search_path=public,pg_temp as $$
  select public.es_personal_activo() and (public.es_administrador() or exists(
    select 1 from public.clientes c where c.id = p_cliente and c.preventista_id = auth.uid()))
$$;

create function public.contactar_marcar(p_cliente uuid, p_estado text, p_quitar boolean default false,
  p_detalle text default null, p_fecha date default null)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare v_fecha date := coalesce(p_fecha, public.contactar_hoy_local());
begin
  if p_estado is null or p_estado not in ('enviado','respondio','visitado') then raise exception 'Estado inválido'; end if;
  if not public.contactar_puede(p_cliente) then raise exception 'Ese cliente no es tuyo'; end if;
  if coalesce(p_quitar, false) then
    delete from public.contactos_clientes where cliente_id = p_cliente and fecha = v_fecha and estado = p_estado;
  else
    insert into public.contactos_clientes(cliente_id, usuario_id, fecha, estado, detalle)
    values (p_cliente, auth.uid(), v_fecha, p_estado, left(p_detalle, 120))
    on conflict (cliente_id, fecha, estado) do update set detalle = coalesce(excluded.detalle, contactos_clientes.detalle),
      usuario_id = excluded.usuario_id, created_at = now();
  end if;
end $$;

-- Lista del día. visitar: los que tienen hoy de día de visita. avisar: los de venta directa o mixta que se visitan
-- el próximo día (si mañana es domingo y nadie tiene domingo, el lunes). Cada cliente trae lo que ya se hizo hoy.
create function public.contactar_dia(p_fecha date default null) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare
  v_hoy date := coalesce(p_fecha, public.contactar_hoy_local());
  v_manana date := v_hoy + 1;
  v_admin boolean := public.es_administrador();
begin
  if not public.es_personal_activo() then raise exception 'Personal inactivo o sin autorización'; end if;
  if extract(isodow from v_manana) = 7 and not exists(
    select 1 from public.clientes where activo is true and dia_visita = 7) then
    v_manana := v_manana + 1;
  end if;
  return (
    with mios as (
      select c.* from public.clientes c
      where c.activo is true and (v_admin or c.preventista_id = auth.uid())
    ), lista as (
      select c.id, c.nombre_comercio, c.propietario, c.telefono, c.zona, c.localidad, c.dia_visita, c.modo_venta,
        c.preventista_id, trim(u.nombre || ' ' || coalesce(u.apellido, '')) as preventista,
        case when c.dia_visita = extract(isodow from v_hoy) then 'visitar' else 'avisar' end as grupo,
        (select max(p.created_at) from public.pedidos p where p.cliente_id = c.id and p.estado <> 'anulado') as ultimo_pedido,
        coalesce((select jsonb_agg(k.estado order by k.estado) from public.contactos_clientes k
          where k.cliente_id = c.id and k.fecha = v_hoy), '[]'::jsonb) as hecho,
        exists(select 1 from public.catalogos_clientes cc join public.usuarios a on a.id = cc.responsable_id
          and a.activo is true and a.rol = 'administrador'
          where cc.cliente_id = c.id and cc.activo) as tiene_catalogo
      from mios c left join public.usuarios u on u.id = c.preventista_id
      where c.dia_visita = extract(isodow from v_hoy)
         or (c.dia_visita = extract(isodow from v_manana) and c.modo_venta in ('venta_directa','mixta'))
    )
    select jsonb_build_object(
      'hoy', v_hoy, 'manana', v_manana,
      'visitar', coalesce((select jsonb_agg(to_jsonb(l) - 'grupo' order by l.zona nulls last, l.nombre_comercio)
        from lista l where l.grupo = 'visitar'), '[]'::jsonb),
      'avisar', coalesce((select jsonb_agg(to_jsonb(l) - 'grupo' order by l.zona nulls last, l.nombre_comercio)
        from lista l where l.grupo = 'avisar'), '[]'::jsonb),
      'sin_dia', (select count(*) from mios where dia_visita is null))
  );
end $$;

-- Enlace del catálogo propio para mandarlo. Si el guardado dura al menos 20 horas más, se reusa; si anda pero
-- vence antes, se le alarga a 36 horas (alcanza para avisar el día anterior); si no hay, se hace uno nuevo.
-- Sin catálogo propio: el administrador lo crea con la lista habitual del cliente; el preventista no.
create function public.contactar_enlace_cliente(p_cliente uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_config public.catalogos_clientes; v_token text; v_vence timestamptz; v_cliente public.clientes;
  v_guardado_vale boolean; v_creado boolean := false;
begin
  if not public.contactar_puede(p_cliente) then raise exception 'Ese cliente no es tuyo'; end if;
  perform public.stock_exigir_operativo();
  select * into v_cliente from public.clientes where id = p_cliente and activo is true for update;
  if not found then raise exception 'Cliente inactivo o inexistente'; end if;
  if not exists(select 1 from public.catalogos_clientes where cliente_id = p_cliente) then
    if not public.es_administrador() then
      raise exception 'Este cliente no tiene catálogo propio. Pedile al administrador que lo arme desde la ficha del cliente';
    end if;
    -- Con la lista habitual del cliente, sin excepciones (guarda el enlace; se alarga abajo).
    perform public.configurar_catalogo_cliente_v2(p_cliente, coalesce(v_cliente.tipo_precio_habitual, 'normal'),
      '{}'::jsonb, '{}'::jsonb, false, true,
      (select id from public.usuarios where id = v_cliente.preventista_id and activo is true and rol = 'preventista'));
    v_creado := true;
  end if;
  select * into v_config from public.catalogos_clientes where cliente_id = p_cliente;
  if not v_config.activo then raise exception 'El catálogo propio de este cliente está apagado (se prende en su ficha)'; end if;
  if not exists(select 1 from public.usuarios where id = v_config.responsable_id and activo is true and rol = 'administrador') then
    raise exception 'El catálogo de este cliente lo armó alguien que ya no es administrador: hay que volver a guardarlo en su ficha';
  end if;
  v_guardado_vale := v_config.enlace is not null
    and v_config.token_hash = encode(sha256(convert_to(v_config.enlace, 'UTF8')), 'hex')
    and v_config.vence_at > clock_timestamp();
  if v_guardado_vale and v_config.vence_at > clock_timestamp() + interval '20 hours' then
    return jsonb_build_object('token', v_config.enlace, 'vence_at', v_config.vence_at, 'nuevo', false);
  end if;
  -- El guardado todavía anda: se le alarga el plazo (el cliente no pierde el que ya tiene). Si no, uno nuevo.
  v_token := case when v_guardado_vale then v_config.enlace
                  else replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '') end;
  v_vence := clock_timestamp() + interval '36 hours';
  update public.catalogos_clientes set token_hash = encode(sha256(convert_to(v_token, 'UTF8')), 'hex'),
    enlace = v_token, vence_at = v_vence, updated_at = now()
  where cliente_id = p_cliente;
  return jsonb_build_object('token', v_token, 'vence_at', v_vence, 'nuevo', v_creado or not v_guardado_vale);
end $$;

-- Catálogos generales vigentes que se pueden mandar (con su enlace si se guardó; los creados antes de esta
-- versión no lo tienen y solo se pueden mandar desde el aparato que los creó).
create function public.contactar_catalogos_generales() returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nombre', c.nombre, 'vence_at', c.vence_at,
    'token', c.enlace) order by c.created_at desc), '[]'::jsonb)
  from public.catalogos_generales c
  where public.es_personal_activo() and (public.es_administrador() or c.creado_por = auth.uid())
    and c.revocado_at is null and c.vence_at > clock_timestamp()
    and public.puede_generar_catalogo_general(c.creado_por)
$$;

do $$
declare f text;
begin
  foreach f in array array['mensajes_listar()', 'mensaje_guardar(uuid,text,text,boolean)', 'mensaje_borrar(uuid)',
    'contactar_hoy_local()', 'contactar_puede(uuid)', 'contactar_marcar(uuid,text,boolean,text,date)',
    'contactar_dia(date)', 'contactar_enlace_cliente(uuid)', 'contactar_catalogos_generales()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
