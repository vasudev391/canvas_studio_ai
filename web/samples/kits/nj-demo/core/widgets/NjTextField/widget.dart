class NjTextField extends StatelessWidget {
  const NjTextField({super.key, required this.label, this.hint, this.controller});
  final String label;
  final String? hint;
  final TextEditingController? controller;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: NjText.caption.copyWith(color: NjColors.textMuted)), const SizedBox(height: 4), TextField(controller: controller, decoration: InputDecoration(hintText: hint))]);
}
