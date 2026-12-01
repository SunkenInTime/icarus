import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/dev/drive/drive_cloud_store.dart'
    show stackingDifference;

void main() {
  const canvas = [
    (id: 'a', kind: 'agent'),
    (id: 'b', kind: 'agent'),
    (id: 't', kind: 'text'),
  ];

  test('the server stacking the page as the canvas does passes', () {
    expect(
      stackingDifference(canvas: canvas, server: const [
        (id: 'a', kind: 'agent', sortIndex: 1),
        (id: 't', kind: 'text', sortIndex: 2),
        (id: 'b', kind: 'agent', sortIndex: 3),
      ]),
      isNull,
    );
  });

  test('the server stacking two agents the other way round fails', () {
    expect(
      stackingDifference(canvas: canvas, server: const [
        (id: 'a', kind: 'agent', sortIndex: 4),
        (id: 'b', kind: 'agent', sortIndex: 3),
        (id: 't', kind: 'text', sortIndex: 2),
      ]),
      'agent [a:4, b:3]',
    );
  });

  test('an item only one side holds fails', () {
    expect(
      stackingDifference(canvas: canvas, server: const [
        (id: 'a', kind: 'agent', sortIndex: 1),
        (id: 'b', kind: 'agent', sortIndex: 3),
      ]),
      'not on the canvas [], not on the server [t]',
    );
  });
}
