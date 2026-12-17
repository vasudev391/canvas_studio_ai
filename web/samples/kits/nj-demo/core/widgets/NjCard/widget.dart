class NjCard extends StatelessWidget {
  const NjCard({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: NjColors.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: NjColors.border)), child: child);
}
