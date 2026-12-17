class NjValuationSummary extends StatelessWidget {
  const NjValuationSummary({super.key, required this.total});
  final num total;
  @override
  Widget build(BuildContext context) => NjCard(child: Text(formatRupees(total), style: NjText.headline.copyWith(color: EvaColors.accent)));
}
