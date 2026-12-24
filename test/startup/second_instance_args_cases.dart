import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/second_instance_args.dart';

void main() {
  test('files opened while Icarus starts open once, in order, before later ones',
      () {
    final args = SecondInstanceArgs();
    args.publish([r'C:\first.ica']);
    args.publish([r'C:\second.ica', r'C:\third.vrf']);
    expect(args.areWaiting, isTrue);

    final opened = <List<String>>[];
    args.openWith(opened.add);
    args.publish([r'C:\later.ica']);

    expect(opened, [
      [r'C:\first.ica'],
      [r'C:\second.ica', r'C:\third.vrf'],
      [r'C:\later.ica'],
    ]);
    expect(args.areWaiting, isFalse);
  });

  test('opening Icarus again without a file leaves nothing waiting', () {
    final args = SecondInstanceArgs()..publish(const []);

    expect(args.areWaiting, isFalse);
  });
}
