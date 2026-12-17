class NjAppBar extends StatelessWidget implements PreferredSizeWidget {
  const NjAppBar({super.key, required this.title, this.showBack = true});
  final String title;
  final bool showBack;
  @override
  Size get preferredSize => const Size.fromHeight(56);
  @override
  Widget build(BuildContext context) => AppBar(backgroundColor: NjColors.primaryDark, title: Text(title, style: NjText.title.copyWith(color: NjColors.onPrimary)));
}
