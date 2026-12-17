class NjAlertBox extends StatelessWidget {
  const NjAlertBox({super.key, required this.message, this.type = NjAlertType.error});
  final String message;
  final NjAlertType type;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), decoration: BoxDecoration(color: type.background, borderRadius: BorderRadius.circular(8)), child: Text(message, style: NjText.body.copyWith(color: type.foreground)));
}
