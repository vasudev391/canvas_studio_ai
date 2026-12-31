import 'attention.dart';

Attention openAttention() => _None();

class _None implements Attention {
  @override
  bool get away => false;
  @override
  NoticePermission get permission => NoticePermission.impossible;
  @override
  Future<void> ask() async {}
  @override
  void notify(String title, String body, {required void Function() onOpen}) {}
  @override
  void ring() {}
}
