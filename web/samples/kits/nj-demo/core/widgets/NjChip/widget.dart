class NjChip extends StatelessWidget {
  const NjChip({super.key, required this.label, this.selected = false});
  final String label;
  final bool selected;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), decoration: BoxDecoration(color: selected ? NjColors.primary : NjColors.chipBg, borderRadius: BorderRadius.circular(16)), child: Text(label, style: NjText.caption.copyWith(color: selected ? NjColors.onPrimary : NjColors.primary)));
}
