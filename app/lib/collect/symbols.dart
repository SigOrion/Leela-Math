/// The symbol set the first recognizer learns.
///
/// `id` is a stable ASCII label used in data files and in the model's
/// labels.txt; `glyph` is what we show to the writer.
///
/// Not included on purpose: the decimal point and the minus/fraction bar
/// difference are decided by size and position in the layout parser, not by
/// the classifier, so "." is left out and "−" stands for any short bar.
class MathSymbol {
  final String id;
  final String glyph;
  final String hint;

  const MathSymbol(this.id, this.glyph, [this.hint = '']);
}

const List<MathSymbol> kSymbols = [
  // Bengali digits
  MathSymbol('bn_0', '০'),
  MathSymbol('bn_1', '১'),
  MathSymbol('bn_2', '২'),
  MathSymbol('bn_3', '৩'),
  MathSymbol('bn_4', '৪'),
  MathSymbol('bn_5', '৫'),
  MathSymbol('bn_6', '৬'),
  MathSymbol('bn_7', '৭'),
  MathSymbol('bn_8', '৮'),
  MathSymbol('bn_9', '৯'),
  // English digits
  MathSymbol('en_0', '0', 'ইংরেজি শূন্য'),
  MathSymbol('en_1', '1', 'ইংরেজি এক'),
  MathSymbol('en_2', '2', 'ইংরেজি দুই'),
  MathSymbol('en_3', '3', 'ইংরেজি তিন'),
  MathSymbol('en_4', '4', 'ইংরেজি চার'),
  MathSymbol('en_5', '5', 'ইংরেজি পাঁচ'),
  MathSymbol('en_6', '6', 'ইংরেজি ছয়'),
  MathSymbol('en_7', '7', 'ইংরেজি সাত'),
  MathSymbol('en_8', '8', 'ইংরেজি আট'),
  MathSymbol('en_9', '9', 'ইংরেজি নয়'),
  // Operators and relations
  MathSymbol('plus', '+'),
  MathSymbol('minus', '−', 'বিয়োগ চিহ্ন'),
  MathSymbol('times', '×', 'গুণ চিহ্ন'),
  MathSymbol('div', '÷', 'ভাগ চিহ্ন'),
  MathSymbol('eq', '='),
  MathSymbol('lt', '<'),
  MathSymbol('gt', '>'),
  MathSymbol('percent', '%'),
  MathSymbol('colon', ':', 'অনুপাত চিহ্ন'),
  MathSymbol('slash', '/'),
  MathSymbol('lparen', '('),
  MathSymbol('rparen', ')'),
  MathSymbol('sqrt', '√', 'বর্গমূল'),
  // Variables and constants
  MathSymbol('var_x', 'x', 'চলক x (গুণ চিহ্ন নয়)'),
  MathSymbol('var_y', 'y'),
  MathSymbol('pi', 'π', 'পাই'),
  // Added for job-exam math: relations, logic, geometry, brackets, variables
  MathSymbol('neq', '≠', 'সমান নয়'),
  MathSymbol('le', '≤', 'ছোট বা সমান'),
  MathSymbol('ge', '≥', 'বড় বা সমান'),
  MathSymbol('pm', '±', 'যোগ-বিয়োগ'),
  MathSymbol('therefore', '∴', 'সুতরাং'),
  MathSymbol('because', '∵', 'যেহেতু'),
  MathSymbol('deg', '°', 'ডিগ্রি চিহ্ন'),
  MathSymbol('angle', '∠', 'কোণ'),
  MathSymbol('triangle', '△', 'ত্রিভুজ'),
  MathSymbol('theta', 'θ', 'থিটা'),
  MathSymbol('cap_a', 'A', 'বড় হাতের A'),
  MathSymbol('cap_b', 'B', 'বড় হাতের B'),
  MathSymbol('cap_c', 'C', 'বড় হাতের C'),
  MathSymbol('cap_d', 'D', 'বড় হাতের D'),
  MathSymbol('lbrack', '['),
  MathSymbol('rbrack', ']'),
  MathSymbol('lbrace', '{'),
  MathSymbol('rbrace', '}'),
  MathSymbol('comma', ',', 'কমা'),
  MathSymbol('taka', '৳', 'টাকা চিহ্ন'),
  MathSymbol('var_a', 'a', 'ছোট হাতের a'),
  MathSymbol('var_b', 'b', 'ছোট হাতের b'),
  MathSymbol('var_c', 'c', 'ছোট হাতের c'),
  MathSymbol('var_n', 'n', 'ছোট হাতের n'),
  MathSymbol('var_r', 'r', 'ছোট হাতের r'),
  MathSymbol('var_t', 't', 'ছোট হাতের t'),
  MathSymbol('var_z', 'z', 'ছোট হাতের z (২ নয়)'),
  // Added after reviewing the job-exam syllabus (BCS, bank, govt jobs)
  MathSymbol('dot', '.', 'দশমিক বিন্দু'),
  MathSymbol('bang', '!', 'ফ্যাক্টোরিয়াল চিহ্ন'),
  MathSymbol('cup', '∪', 'সংযোগ (সেট)'),
  MathSymbol('cap', '∩', 'ছেদ (সেট)'),
  MathSymbol('arrow', '→', 'তীর'),
  MathSymbol('cap_p', 'P', 'বড় হাতের P (আসল)'),
  MathSymbol('cap_s', 'S', 'বড় হাতের S (সমষ্টি), ছোট s থেকে বড় করে'),
  MathSymbol('var_d', 'd', 'ছোট হাতের d'),
  MathSymbol('var_h', 'h', 'ছোট হাতের h'),
  MathSymbol('var_m', 'm', 'ছোট হাতের m'),
];
