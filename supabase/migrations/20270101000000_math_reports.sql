-- Free-text problem reports from the test app (note + screen + ink).
create table if not exists public.math_reports (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  note        text not null check (char_length(note) between 1 and 20000),
  question    text check (question is null or char_length(question) <= 2000),
  lines       jsonb check (lines is null or pg_column_size(lines) <= 50000),
  strokes     jsonb check (strokes is null or pg_column_size(strokes) <= 400000),
  details     jsonb check (details is null or pg_column_size(details) <= 50000),
  screen_png  text check (screen_png is null or char_length(screen_png) <= 1500000),
  app_version text check (app_version is null or char_length(app_version) <= 20),
  build       int
);
alter table public.math_reports enable row level security;
revoke all on table public.math_reports from anon, authenticated;
grant insert (note, question, lines, strokes, details, screen_png, app_version, build)
  on table public.math_reports to anon, authenticated;
create policy "app can submit reports" on public.math_reports
  for insert to anon, authenticated with check (true);
