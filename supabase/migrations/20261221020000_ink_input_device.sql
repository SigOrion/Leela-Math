-- Record whether a sample was written with a finger or a stylus, plus the
-- browser's pointer type (capacitive styluses report "touch", active pens "pen").
alter table public.math_ink_samples
  add column if not exists input text check (input is null or input in ('finger', 'stylus')),
  add column if not exists pointer_type text check (pointer_type is null or pointer_type in ('touch', 'pen', 'mouse'));
grant insert (input, pointer_type) on table public.math_ink_samples to anon, authenticated;
