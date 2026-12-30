-- =====================================================================
-- Guía de color · Comunidad Kairos
-- Se puede correr las veces que quieras: no da error si ya existe algo.
-- ANTES DE CORRERLO: cambiá TU_EMAIL (casi al final) por tu email.
-- =====================================================================

-- ---------- Tablas ----------
create table if not exists public.trabajos (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  tipo text,
  nota text,
  foto text,
  created_at timestamptz not null default now()
);
alter table public.trabajos add column if not exists autor text;
alter table public.trabajos add column if not exists estado text not null default 'visible';
alter table public.trabajos drop constraint if exists trabajos_estado_ok;
alter table public.trabajos add constraint trabajos_estado_ok check (estado in ('visible','pendiente','oculto'));

create table if not exists public.admins (user_id uuid primary key references auth.users on delete cascade);

-- Estado de cada usuario: si aceptó las reglas, si ya tiene la primera foto aprobada y si está bloqueado
create table if not exists public.usuarios (
  user_id uuid primary key references auth.users on delete cascade,
  reglas_at timestamptz,
  aprobado boolean not null default false,
  bloqueado boolean not null default false
);

create table if not exists public.perfiles (
  user_id uuid primary key default auth.uid() references auth.users on delete cascade,
  nombre text, barberia text, ciudad text, bio text, instagram text, foto text,
  updated_at timestamptz not null default now()
);
alter table public.perfiles add column if not exists foto_pendiente text;
-- El primer video de cada usuario también lo aprueba un administrador, aunque ya tenga fotos aprobadas
alter table public.usuarios add column if not exists video_aprobado boolean not null default false;

create table if not exists public.denuncias (
  trabajo_id uuid not null references public.trabajos on delete cascade,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  created_at timestamptz not null default now(),
  primary key (trabajo_id, user_id)
);

-- Palabras prohibidas: se escriben en minúscula y sin tildes. Podés sumar o sacar desde Table Editor.
create table if not exists public.palabras_prohibidas (palabra text primary key);
insert into public.palabras_prohibidas (palabra) values
 ('puto'),('puta'),('putos'),('putas'),('hdp'),('hijo de puta'),('hija de puta'),('pelotudo'),('pelotuda'),
 ('forro'),('forra'),('conchudo'),('conchuda'),('concha de tu madre'),('la concha'),('culiado'),('culiada'),
 ('trolo'),('trola'),('sorete'),('mogolico'),('mogolica'),('imbecil'),('idiota'),('estupido'),('estupida'),
 ('tarado'),('tarada'),('mierda'),('choto'),('pija'),('poronga'),('chupala'),('garcha'),('cogete'),('violador')
on conflict do nothing;

alter table public.trabajos enable row level security;
alter table public.admins enable row level security;
alter table public.usuarios enable row level security;
alter table public.perfiles enable row level security;
alter table public.denuncias enable row level security;
alter table public.palabras_prohibidas enable row level security;

grant select, insert, delete on public.trabajos to authenticated;
grant select on public.admins to authenticated;
grant select on public.usuarios to authenticated;
grant select, insert, update on public.perfiles to authenticated;
grant select, insert on public.denuncias to authenticated;
revoke all on public.palabras_prohibidas from anon, authenticated;

-- ---------- Funciones de ayuda ----------
create or replace function public.es_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

create or replace function public.puede_publicar() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.usuarios u where u.user_id = auth.uid() and u.reglas_at is not null and not u.bloqueado);
$$;

create or replace function public.es_aprobado(uid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.usuarios where user_id = uid and aprobado)
      or exists (select 1 from public.admins where user_id = uid);
$$;

create or replace function public.tiene_prohibidas(t text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.palabras_prohibidas p
    where translate(lower(coalesce(t,'')), 'áéíóúüñ', 'aeiouun') ~ ('\m' || p.palabra || '\M')
  );
$$;

-- Aceptar las reglas (lo llama la guía al crear la cuenta)
create or replace function public.aceptar_reglas() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'SIN_SESION'; end if;
  insert into public.usuarios (user_id, reglas_at) values (auth.uid(), now())
  on conflict (user_id) do update set reglas_at = coalesce(public.usuarios.reglas_at, now());
end $$;

-- ---------- Controles automáticos al publicar ----------
create or replace function public.trabajos_antes() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.user_id := auth.uid();
  new.created_at := now();
  if public.tiene_prohibidas(new.nota) or public.tiene_prohibidas(new.autor) then
    raise exception 'PALABRA_PROHIBIDA';
  end if;
  if new.foto is not null and split_part(new.foto, '/', 1) <> auth.uid()::text then
    raise exception 'FOTO_INVALIDA';
  end if;
  if new.foto is not null and (not public.es_aprobado(auth.uid())
     or (new.foto ~* '\.(mp4|mov|webm)$' and not exists (select 1 from public.usuarios where user_id = auth.uid() and video_aprobado))) then
    new.estado := 'pendiente';   -- primera foto o primer video: lo aprueba un administrador
  else
    new.estado := 'visible';
  end if;
  return new;
end $$;
drop trigger if exists trabajos_antes on public.trabajos;
create trigger trabajos_antes before insert on public.trabajos for each row execute function public.trabajos_antes();

create or replace function public.perfiles_antes() returns trigger
language plpgsql security definer set search_path = public as $$
declare vieja text;
begin
  if public.tiene_prohibidas(new.nombre) or public.tiene_prohibidas(new.barberia) or public.tiene_prohibidas(new.ciudad)
     or public.tiene_prohibidas(new.bio) or public.tiene_prohibidas(new.instagram) then
    raise exception 'PALABRA_PROHIBIDA';
  end if;
  if tg_op = 'INSERT' then vieja := null; else vieja := old.foto; end if;
  if new.foto is distinct from vieja and new.foto is not null then
    if split_part(new.foto, '/', 1) <> new.user_id::text then raise exception 'FOTO_INVALIDA'; end if;
    if not public.es_aprobado(new.user_id) then
      new.foto_pendiente := new.foto;   -- la foto nueva espera aprobación
      new.foto := vieja;
    end if;
  end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists perfiles_antes on public.perfiles;
create trigger perfiles_antes before insert or update on public.perfiles for each row execute function public.perfiles_antes();

-- Con 3 denuncias de personas distintas, la publicación se oculta sola
create or replace function public.denuncias_despues() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.denuncias where trabajo_id = new.trabajo_id) >= 3 then
    update public.trabajos set estado = 'oculto' where id = new.trabajo_id and estado = 'visible';
  end if;
  return new;
end $$;
drop trigger if exists denuncias_despues on public.denuncias;
create trigger denuncias_despues after insert on public.denuncias for each row execute function public.denuncias_despues();

-- ---------- Acciones del administrador ----------
create or replace function public.moderar_trabajo(p_id uuid, p_accion text) returns void
language plpgsql security definer set search_path = public as $$
declare autor_id uuid; v_foto text;
begin
  if not public.es_admin() then raise exception 'SOLO_ADMIN'; end if;
  select user_id, foto into autor_id, v_foto from public.trabajos where id = p_id;
  if p_accion = 'mostrar' then
    update public.trabajos set estado = 'visible' where id = p_id;
    delete from public.denuncias where trabajo_id = p_id;
    insert into public.usuarios (user_id, aprobado) values (autor_id, true)
    on conflict (user_id) do update set aprobado = true;
    if v_foto ~* '\.(mp4|mov|webm)$' then
      update public.usuarios set video_aprobado = true where user_id = autor_id;
    end if;
  elsif p_accion = 'ocultar' then
    update public.trabajos set estado = 'oculto' where id = p_id;
  elsif p_accion = 'borrar' then
    delete from public.trabajos where id = p_id;
  end if;
end $$;

create or replace function public.moderar_foto_perfil(p_uid uuid, p_aprobar boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'SOLO_ADMIN'; end if;
  if p_aprobar then
    insert into public.usuarios (user_id, aprobado) values (p_uid, true)
    on conflict (user_id) do update set aprobado = true;
    update public.perfiles set foto = foto_pendiente, foto_pendiente = null where user_id = p_uid and foto_pendiente is not null;
  else
    update public.perfiles set foto_pendiente = null where user_id = p_uid;
  end if;
end $$;

create or replace function public.bloquear_usuario(p_uid uuid, p_bloquear boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'SOLO_ADMIN'; end if;
  insert into public.usuarios (user_id, bloqueado) values (p_uid, p_bloquear)
  on conflict (user_id) do update set bloqueado = p_bloquear;
  if p_bloquear then
    update public.trabajos set estado = 'oculto' where user_id = p_uid and estado <> 'oculto';
  end if;
end $$;

revoke execute on function public.aceptar_reglas(), public.moderar_trabajo(uuid,text), public.moderar_foto_perfil(uuid,boolean), public.bloquear_usuario(uuid,boolean) from public, anon;
grant execute on function public.aceptar_reglas(), public.moderar_trabajo(uuid,text), public.moderar_foto_perfil(uuid,boolean), public.bloquear_usuario(uuid,boolean) to authenticated;

-- ---------- Permisos (quién ve y quién hace qué) ----------
drop policy if exists "ver si soy admin" on public.admins;
create policy "ver si soy admin" on public.admins for select to authenticated using (user_id = auth.uid());
-- Todos pueden ver quiénes son administradores, para mostrar el verificado al lado del nombre
drop policy if exists "ver administradores" on public.admins;
create policy "ver administradores" on public.admins for select to authenticated using (true);

drop policy if exists "ver mi estado" on public.usuarios;
create policy "ver mi estado" on public.usuarios for select to authenticated using (user_id = auth.uid() or public.es_admin());

drop policy if exists "ver mis trabajos" on public.trabajos;
drop policy if exists "ver trabajos de la comunidad" on public.trabajos;
create policy "ver trabajos de la comunidad" on public.trabajos for select to authenticated
  using (estado = 'visible' or user_id = auth.uid() or public.es_admin());
drop policy if exists "crear mis trabajos" on public.trabajos;
create policy "crear mis trabajos" on public.trabajos for insert to authenticated
  with check (auth.uid() = user_id and public.puede_publicar());
drop policy if exists "borrar mis trabajos" on public.trabajos;
create policy "borrar mis trabajos" on public.trabajos for delete to authenticated
  using (auth.uid() = user_id or public.es_admin());

drop policy if exists "ver perfiles" on public.perfiles;
create policy "ver perfiles" on public.perfiles for select to authenticated using (true);
drop policy if exists "crear mi perfil" on public.perfiles;
create policy "crear mi perfil" on public.perfiles for insert to authenticated with check (auth.uid() = user_id and public.puede_publicar());
drop policy if exists "editar mi perfil" on public.perfiles;
create policy "editar mi perfil" on public.perfiles for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id and public.puede_publicar());

drop policy if exists "ver denuncias" on public.denuncias;
create policy "ver denuncias" on public.denuncias for select to authenticated using (user_id = auth.uid() or public.es_admin());
drop policy if exists "denunciar" on public.denuncias;
create policy "denunciar" on public.denuncias for insert to authenticated with check (auth.uid() = user_id and public.puede_publicar());

-- ---------- Fotos ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('trabajos', 'trabajos', false, 5242880, array['image/jpeg'])
on conflict (id) do nothing;
-- Videos cortos (hasta 15 segundos y 25 MB) además de fotos
update storage.buckets set file_size_limit = 26214400,
  allowed_mime_types = array['image/jpeg','video/mp4','video/quicktime','video/webm'] where id = 'trabajos';
drop policy if exists "ver mis fotos" on storage.objects;
drop policy if exists "ver fotos de la comunidad" on storage.objects;
create policy "ver fotos de la comunidad" on storage.objects for select to authenticated
  using (bucket_id = 'trabajos' and (
    (storage.foldername(objects.name))[1] = auth.uid()::text
    or public.es_admin()
    or exists (select 1 from public.trabajos t where t.foto = objects.name and t.estado = 'visible')
    or exists (select 1 from public.perfiles p where p.foto = objects.name)
  ));
drop policy if exists "subir mis fotos" on storage.objects;
create policy "subir mis fotos" on storage.objects for insert to authenticated
  with check (bucket_id = 'trabajos' and (storage.foldername(name))[1] = auth.uid()::text and public.puede_publicar());
drop policy if exists "borrar mis fotos" on storage.objects;
create policy "borrar mis fotos" on storage.objects for delete to authenticated
  using (bucket_id = 'trabajos' and ((storage.foldername(name))[1] = auth.uid()::text or public.es_admin()));

-- ---------- Me gusta y comentarios ----------
create table if not exists public.likes (
  trabajo_id uuid not null references public.trabajos on delete cascade,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  created_at timestamptz not null default now(),
  primary key (trabajo_id, user_id)
);
create table if not exists public.comentarios (
  id uuid primary key default gen_random_uuid(),
  trabajo_id uuid not null references public.trabajos on delete cascade,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  autor text,
  texto text not null check (char_length(texto) between 1 and 300),
  created_at timestamptz not null default now()
);
alter table public.likes enable row level security;
alter table public.comentarios enable row level security;
grant select, insert, delete on public.likes to authenticated;
grant select, insert, delete on public.comentarios to authenticated;

create or replace function public.comentarios_antes() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.user_id := auth.uid();
  new.created_at := now();
  if public.tiene_prohibidas(new.texto) or public.tiene_prohibidas(new.autor) then raise exception 'PALABRA_PROHIBIDA'; end if;
  return new;
end $$;
drop trigger if exists comentarios_antes on public.comentarios;
create trigger comentarios_antes before insert on public.comentarios for each row execute function public.comentarios_antes();

drop policy if exists "ver likes" on public.likes;
create policy "ver likes" on public.likes for select to authenticated using (true);
drop policy if exists "dar like" on public.likes;
create policy "dar like" on public.likes for insert to authenticated
  with check (auth.uid() = user_id and public.puede_publicar()
              and exists (select 1 from public.trabajos t where t.id = trabajo_id and t.estado = 'visible'));
drop policy if exists "sacar like" on public.likes;
create policy "sacar like" on public.likes for delete to authenticated using (auth.uid() = user_id);

drop policy if exists "ver comentarios" on public.comentarios;
create policy "ver comentarios" on public.comentarios for select to authenticated
  using (exists (select 1 from public.trabajos t where t.id = trabajo_id and (t.estado = 'visible' or t.user_id = auth.uid() or public.es_admin())));
drop policy if exists "comentar" on public.comentarios;
create policy "comentar" on public.comentarios for insert to authenticated
  with check (auth.uid() = user_id and public.puede_publicar()
              and exists (select 1 from public.trabajos t where t.id = trabajo_id and t.estado = 'visible'));
drop policy if exists "borrar comentario" on public.comentarios;
create policy "borrar comentario" on public.comentarios for delete to authenticated using (auth.uid() = user_id or public.es_admin());

-- Denuncias de comentarios: con 3 se oculta sola hasta que la revise un administrador
alter table public.comentarios add column if not exists oculto boolean not null default false;
create table if not exists public.denuncias_com (
  comentario_id uuid not null references public.comentarios on delete cascade,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  created_at timestamptz not null default now(),
  primary key (comentario_id, user_id)
);
alter table public.denuncias_com enable row level security;
grant select, insert on public.denuncias_com to authenticated;
drop policy if exists "ver denuncias com" on public.denuncias_com;
create policy "ver denuncias com" on public.denuncias_com for select to authenticated using (user_id = auth.uid() or public.es_admin());
drop policy if exists "denunciar com" on public.denuncias_com;
create policy "denunciar com" on public.denuncias_com for insert to authenticated with check (auth.uid() = user_id and public.puede_publicar());
create or replace function public.denuncias_com_despues() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.denuncias_com where comentario_id = new.comentario_id) >= 3 then
    update public.comentarios set oculto = true where id = new.comentario_id;
  end if;
  return new;
end $$;
drop trigger if exists denuncias_com_despues on public.denuncias_com;
create trigger denuncias_com_despues after insert on public.denuncias_com for each row execute function public.denuncias_com_despues();
create or replace function public.moderar_comentario(p_id uuid, p_mostrar boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'SOLO_ADMIN'; end if;
  if p_mostrar then
    update public.comentarios set oculto = false where id = p_id;
    delete from public.denuncias_com where comentario_id = p_id;
  else
    delete from public.comentarios where id = p_id;
  end if;
end $$;
revoke execute on function public.moderar_comentario(uuid,boolean) from public, anon;
grant execute on function public.moderar_comentario(uuid,boolean) to authenticated;
drop policy if exists "ver comentarios" on public.comentarios;
create policy "ver comentarios" on public.comentarios for select to authenticated
  using ((not oculto or user_id = auth.uid() or public.es_admin())
         and exists (select 1 from public.trabajos t where t.id = trabajo_id and (t.estado = 'visible' or t.user_id = auth.uid() or public.es_admin())));

-- ---------- Seguir a otros barberos ----------
create table if not exists public.seguidores (
  seguidor uuid not null default auth.uid() references auth.users on delete cascade,
  seguido uuid not null references auth.users on delete cascade,
  created_at timestamptz not null default now(),
  primary key (seguidor, seguido),
  check (seguidor <> seguido)
);
alter table public.seguidores enable row level security;
grant select, insert, delete on public.seguidores to authenticated;
drop policy if exists "ver seguidores" on public.seguidores;
create policy "ver seguidores" on public.seguidores for select to authenticated using (true);
drop policy if exists "seguir" on public.seguidores;
create policy "seguir" on public.seguidores for insert to authenticated with check (auth.uid() = seguidor);
drop policy if exists "dejar de seguir" on public.seguidores;
create policy "dejar de seguir" on public.seguidores for delete to authenticated using (auth.uid() = seguidor);

-- ---------- Reseñas: ideas y sugerencias que lee solo el administrador ----------
create table if not exists public.resenas (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  autor text,
  texto text not null check (char_length(texto) between 1 and 1000),
  created_at timestamptz not null default now()
);
alter table public.resenas enable row level security;
grant select, insert, delete on public.resenas to authenticated;
drop policy if exists "dejar resena" on public.resenas;
create policy "dejar resena" on public.resenas for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists "ver resenas" on public.resenas;
create policy "ver resenas" on public.resenas for select to authenticated using (public.es_admin() or user_id = auth.uid());
drop policy if exists "borrar resenas" on public.resenas;
create policy "borrar resenas" on public.resenas for delete to authenticated using (public.es_admin());

-- ---------- Hacerte administrador ----------
-- Cambiá TU_EMAIL por el email con el que creaste tu cuenta en la guía (dejá las comillas).
insert into public.admins (user_id) select id from auth.users where email = 'TU_EMAIL' on conflict do nothing;
insert into public.usuarios (user_id, reglas_at, aprobado)
  select id, now(), true from auth.users where email = 'TU_EMAIL'
  on conflict (user_id) do update set aprobado = true, reglas_at = coalesce(public.usuarios.reglas_at, now());
update public.usuarios set video_aprobado = true where user_id in (select id from auth.users where email = 'TU_EMAIL');
