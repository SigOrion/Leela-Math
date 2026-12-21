-- Handwriting samples collected from the web page (web/index.html).
-- Anyone with the publishable key may INSERT; nobody but the service role can
-- read, change or delete. Checks keep junk and oversized rows out.

create table if not exists public.math_ink_samples (
  id          bigint generated always as identity primary key,
  label       text not null check (label in (
                'bn_0','bn_1','bn_2','bn_3','bn_4','bn_5','bn_6','bn_7','bn_8','bn_9',
                'en_0','en_1','en_2','en_3','en_4','en_5','en_6','en_7','en_8','en_9',
                'plus','minus','times','div','eq','lt','gt','percent','colon',
                'slash','lparen','rparen','sqrt','var_x','var_y','pi')),
  writer      text not null check (writer ~ '^[a-z0-9]{4,40}$'),
  canvas      int[] check (canvas is null or array_length(canvas, 1) = 2),
  strokes     jsonb not null check (
                jsonb_typeof(strokes) = 'array'
                and jsonb_array_length(strokes) between 1 and 40
                and pg_column_size(strokes) < 100000),
  source      text not null default 'web' check (source in ('web', 'app')),
  user_agent  text check (char_length(user_agent) <= 300),
  created_at  timestamptz not null default now()
);

create index if not exists math_ink_samples_writer_idx on public.math_ink_samples (writer);

alter table public.math_ink_samples enable row level security;

revoke all on table public.math_ink_samples from anon, authenticated;
grant insert (label, writer, canvas, strokes, source, user_agent)
  on table public.math_ink_samples to anon, authenticated;

drop policy if exists "anyone can submit samples" on public.math_ink_samples;
create policy "anyone can submit samples"
  on public.math_ink_samples
  for insert
  to anon, authenticated
  with check (true);
