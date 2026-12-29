-- Guía de color: tabla y fotos de "Mis trabajos". Cada usuario ve solo lo suyo.
create table if not exists public.trabajos (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  tipo text,
  nota text,
  foto text,
  created_at timestamptz not null default now()
);
alter table public.trabajos enable row level security;
grant select, insert, delete on public.trabajos to authenticated;
create policy "ver mis trabajos" on public.trabajos for select to authenticated using (auth.uid() = user_id);
create policy "crear mis trabajos" on public.trabajos for insert to authenticated with check (auth.uid() = user_id);
create policy "borrar mis trabajos" on public.trabajos for delete to authenticated using (auth.uid() = user_id);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('trabajos', 'trabajos', false, 5242880, array['image/jpeg'])
on conflict (id) do nothing;
create policy "ver mis fotos" on storage.objects for select to authenticated using (bucket_id = 'trabajos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "subir mis fotos" on storage.objects for insert to authenticated with check (bucket_id = 'trabajos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "borrar mis fotos" on storage.objects for delete to authenticated using (bucket_id = 'trabajos' and (storage.foldername(name))[1] = auth.uid()::text);
