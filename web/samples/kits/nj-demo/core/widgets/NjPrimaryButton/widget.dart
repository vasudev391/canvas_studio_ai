class NjPrimaryButton extends StatelessWidget {
  const NjPrimaryButton({super.key, required this.label, this.onPressed});
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => SizedBox(width: double.infinity, child: ElevatedButton(onPressed: onPressed, style: ElevatedButton.styleFrom(backgroundColor: NjColors.primary, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))), child: Text(label, style: NjText.bodyStrong)));
}
