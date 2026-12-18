// The review's tax line shows a taxable amount (the model's `subtotal_<rate>`) only when it is plausible for
// its rate: tax ≈ base × rate/(100+rate) (tax included) or base × rate/100 (tax added), within a few yen of
// rounding. A base that equals the tax, or any other impossible base, is never shown: the line then reads
// "8% tax ¥70". Display only: the app never sends `subtotal_<rate>` to the core.
// Known miss (receipt model, frozen for v1): on an inclusive-tax receipt that prints only "(内消費税等8% ¥70)"
// the model puts the tax into subtotal_8 as well.

/// Rounding slack in yen between the printed tax and the one computed from the base.
const int kTaxSlackYen = 3;

/// [base] when it is a plausible taxable amount for [rate] given [tax], else null. Without a tax there is
/// nothing to check against: a positive base is kept.
num? plausibleTaxBase(int rate, num? base, num? tax) {
  if (base == null || base <= 0) return null;
  if (tax == null) return base;
  if (base <= tax) return null;
  final inclusive = base * rate / (100 + rate), exclusive = base * rate / 100;
  if ((inclusive - tax).abs() <= kTaxSlackYen || (exclusive - tax).abs() <= kTaxSlackYen) return base;
  return null;
}
