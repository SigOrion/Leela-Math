-- 10 more symbols from the job-exam syllabus review (73 labels in total).
alter table public.math_ink_samples drop constraint if exists math_ink_samples_label_check;
alter table public.math_ink_samples add constraint math_ink_samples_label_check check (label in (
    'bn_0', 'bn_1', 'bn_2', 'bn_3', 'bn_4', 'bn_5', 'bn_6', 'bn_7', 'bn_8', 'bn_9',
    'en_0', 'en_1', 'en_2', 'en_3', 'en_4', 'en_5', 'en_6', 'en_7', 'en_8', 'en_9',
    'plus', 'minus', 'times', 'div', 'eq', 'lt', 'gt', 'percent', 'colon', 'slash',
    'lparen', 'rparen', 'sqrt', 'var_x', 'var_y', 'pi', 'neq', 'le', 'ge', 'pm',
    'therefore', 'because', 'deg', 'angle', 'triangle', 'theta', 'cap_a', 'cap_b', 'cap_c', 'cap_d',
    'lbrack', 'rbrack', 'lbrace', 'rbrace', 'comma', 'taka', 'var_a', 'var_b', 'var_c', 'var_n',
    'var_r', 'var_t', 'var_z', 'dot', 'bang', 'cup', 'cap', 'arrow', 'cap_p', 'cap_s',
    'var_d', 'var_h', 'var_m'));
