-- Guía de color: trabajos de la comunidad. Se puede correr más de una vez sin error.
create table if not exists public.trabajos (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  tipo text,
  nota text,
  foto text,
  created_at timestamptz not null default now()
);
alter table public.trabajos add column if not exists autor text;
alter table public.trabajos enable row level security;
grant select, insert, delete on public.trabajos to authenticated;

-- Administradores (pueden borrar cualquier publicación)
create table if not exists public.admins (user_id uuid primary key references auth.users on delete cascade);
alter table public.admins enable row level security;
grant select on public.admins to authenticated;
drop policy if exists "ver si soy admin" on public.admins;
create policy "ver si soy admin" on public.admins for select to authenticated using (user_id = auth.uid());

-- Publicaciones: todos los que tienen cuenta las ven; cada uno publica lo suyo; borra el dueño o un admin
drop policy if exists "ver mis trabajos" on public.trabajos;
drop policy if exists "ver trabajos de la comunidad" on public.trabajos;
create policy "ver trabajos de la comunidad" on public.trabajos for select to authenticated using (true);
drop policy if exists "crear mis trabajos" on public.trabajos;
create policy "crear mis trabajos" on public.trabajos for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists "borrar mis trabajos" on public.trabajos;
create policy "borrar mis trabajos" on public.trabajos for delete to authenticated
  using (auth.uid() = user_id or exists (select 1 from public.admins a where a.user_id = auth.uid()));

-- Fotos
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('trabajos', 'trabajos', false, 5242880, array['image/jpeg'])
on conflict (id) do nothing;
drop policy if exists "ver mis fotos" on storage.objects;
drop policy if exists "ver fotos de la comunidad" on storage.objects;
create policy "ver fotos de la comunidad" on storage.objects for select to authenticated using (bucket_id = 'trabajos');
drop policy if exists "subir mis fotos" on storage.objects;
create policy "subir mis fotos" on storage.objects for insert to authenticated
  with check (bucket_id = 'trabajos' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "borrar mis fotos" on storage.objects;
create policy "borrar mis fotos" on storage.objects for delete to authenticated
  using (bucket_id = 'trabajos' and ((storage.foldername(name))[1] = auth.uid()::text
         or exists (select 1 from public.admins a where a.user_id = auth.uid())));

-- Consejos y tips (texto). Para que solo los admins puedan escribir, cambiá "true" por
-- "exists (select 1 from public.admins a where a.user_id = auth.uid())" en la política "crear consejos".
create table if not exists public.consejos (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  autor text,
  texto text not null check (char_length(texto) <= 600),
  created_at timestamptz not null default now()
);
alter table public.consejos enable row level security;
grant select, insert, delete on public.consejos to authenticated;
drop policy if exists "ver consejos" on public.consejos;
create policy "ver consejos" on public.consejos for select to authenticated using (true);
drop policy if exists "crear consejos" on public.consejos;
create policy "crear consejos" on public.consejos for insert to authenticated with check (auth.uid() = user_id and true);
drop policy if exists "borrar consejos" on public.consejos;
create policy "borrar consejos" on public.consejos for delete to authenticated
  using (auth.uid() = user_id or exists (select 1 from public.admins a where a.user_id = auth.uid()));

-- Hacerte administrador: cambiá TU_EMAIL por el email con el que creaste tu cuenta en la guía
insert into public.admins (user_id) select id from auth.users where email = 'TU_EMAIL' on conflict do nothing;
