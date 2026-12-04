-- Contador de Células: banco (Supabase / Postgres)
-- Cada pessoa só enxerga e mexe nos próprios dados (RLS).

create table if not exists public.perfis (
  id uuid primary key references auth.users(id) on delete cascade,
  nome text,
  prefs jsonb not null default '{}'::jsonb,
  criado_em timestamptz not null default now()
);

create table if not exists public.contagens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  titulo text,
  notas text,
  diluicao numeric,
  volume_ml numeric,
  n_quadrantes int,
  vivas int,
  mortas int,
  media_vivas numeric,
  concentracao numeric,      -- células viáveis/mL
  viabilidade numeric        -- %
);
create index if not exists contagens_user_idx on public.contagens(user_id, criado_em desc);

create table if not exists public.fotos (
  id uuid primary key default gen_random_uuid(),
  contagem_id uuid not null references public.contagens(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  quadrante int not null,
  caminho text not null,     -- caminho no bucket "fotos"
  largura int, altura int,
  quad jsonb,                -- 4 cantos do quadrado
  bordas text,
  celulas jsonb,             -- [{x,y,r,morta,conta,manual}] já corrigidas: base de treino
  auto_celulas jsonb,        -- o que o detector achou sozinho (para medir acerto)
  parametros jsonb,          -- raio, sensibilidade etc.
  vivas int, mortas int,
  criado_em timestamptz not null default now()
);
create index if not exists fotos_contagem_idx on public.fotos(contagem_id);

alter table public.perfis enable row level security;
alter table public.contagens enable row level security;
alter table public.fotos enable row level security;

drop policy if exists "perfil proprio" on public.perfis;
create policy "perfil proprio" on public.perfis for all to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

drop policy if exists "contagens proprias" on public.contagens;
create policy "contagens proprias" on public.contagens for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

drop policy if exists "fotos proprias" on public.fotos;
create policy "fotos proprias" on public.fotos for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- cria o perfil sozinho quando a pessoa entra pela primeira vez
create or replace function public.novo_perfil() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.perfis (id, nome) values (new.id, coalesce(new.raw_user_meta_data->>'nome', split_part(new.email, '@', 1)))
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists ao_criar_usuario on auth.users;
create trigger ao_criar_usuario after insert on auth.users for each row execute function public.novo_perfil();

-- armazenamento das fotos: bucket privado, cada um na pasta com o próprio id
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos', 'fotos', false, 8388608, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

drop policy if exists "fotos: ler as proprias" on storage.objects;
create policy "fotos: ler as proprias" on storage.objects for select to authenticated
  using (bucket_id = 'fotos' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "fotos: enviar as proprias" on storage.objects;
create policy "fotos: enviar as proprias" on storage.objects for insert to authenticated
  with check (bucket_id = 'fotos' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "fotos: trocar as proprias" on storage.objects;
create policy "fotos: trocar as proprias" on storage.objects for update to authenticated
  using (bucket_id = 'fotos' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "fotos: apagar as proprias" on storage.objects;
create policy "fotos: apagar as proprias" on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and (storage.foldername(name))[1] = (select auth.uid())::text);

-- v2: modo (camara | foto | digitar) e números por quadrante
alter table public.contagens add column if not exists modo text, add column if not exists quadrantes jsonb;
