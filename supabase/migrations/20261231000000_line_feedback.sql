-- Whole written lines sent from the test app with what the writer meant.
-- Insert-only for the app (anon); reading needs the service key.
create table if not exists public.math_line_feedback (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  ok          boolean not null,
  want        text not null check (char_length(want) between 1 and 300),
  got         text check (char_length(got) <= 300),
  strokes     jsonb not null check (jsonb_typeof(strokes) = 'array' and pg_column_size(strokes) < 400000),
  chunks      jsonb check (chunks is null or pg_column_size(chunks) < 20000),
  device      text check (char_length(device) <= 200),
  app_version text check (char_length(app_version) <= 40),
  pad_w       real,
  pad_h       real
);
alter table public.math_line_feedback enable row level security;
revoke all on table public.math_line_feedback from anon, authenticated;
grant insert (ok, want, got, strokes, chunks, device, app_version, pad_w, pad_h)
  on table public.math_line_feedback to anon, authenticated;
drop policy if exists "app can submit feedback" on public.math_line_feedback;
create policy "app can submit feedback" on public.math_line_feedback
  for insert to anon, authenticated with check (true);
