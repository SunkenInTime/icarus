import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/cloud/op_facts.dart'
    show revisionOfRow, rowDigest;
import 'package:test/test.dart';

import 'cloud_model_test.dart' show Model;
import 'cloud_support.dart';

Model begun() {
  final model = Model(2, teammates: false, folding: true)..begin();
  return model;
}

void onServer(Model model, StrategyOp op) {
  switch (applyOp(model.server.rows, op)) {
    case final OpApplied done:
      model.server.write(done);
    case final other:
      fail('$op did not apply on the server: $other');
  }
}

void main() {
  test('a replayed answer to a page add the server applied after the last '
      'list read keeps the page drawn until a read shows it', () {
    final model = begun();
    model.edit(
      pageAdd(
        'add',
        'page-3',
        expected: model.client.visible.strategy.revision,
        sortIndex: 2,
      ),
    );
    model.claim();
    final (attempt, owner, ops, basis, _) = model.inFlight.removeAt(0);
    model.apply(
      TransportFailed(attempt, TransportFailure.network, at: model.clock),
      'lost $attempt',
    );
    model.held.add((owner, ops, basis));
    model.arrive(model.server.listed(), 'read strategy', reliable: true);
    model.pass(const Duration(minutes: 1));
    model.claim();
    expect(model.inFlight, hasLength(1));
    model.deliverHeld();
    expect(model.server.rows.page('page-3'), isA<LivePage>());
    model.deliver(reliable: true);
    expect(model.client.queue.entries, isEmpty);
    expect(model.client.visible.page('page-3'), isA<LivePage>());
  });

  test('a page result showing a page gone leaves no row of that page in what '
      'the model draws from, as the store drops it', () {
    final model = begun();
    onServer(
      model,
      pageDelete('t', 'page-b', expected: model.server.rows.strategy.revision),
    );
    model.arrive(
      pageReadOf(model.server.rows, 'page-b'),
      'read page-b',
      reliable: true,
    );
    expect(model.client.queue.shown.pages.containsKey('page-b'), isFalse);
    expect(model.client.base.page('page-b'), isNull);
  });

  test('the server history keeps what a page held at a revision after a '
      'delete that keeps that revision', () {
    final model = begun();
    final page = model.server.rows.page('page-b')! as LivePage;
    onServer(
      model,
      PagePatchOp(
        opId: 't-rename',
        pagePublicId: 'page-b',
        expectedPageRevision: page.revision,
        name: 'Mine',
      ),
    );
    model.recordHistory();
    final renamed = model.server.rows.page('page-b')! as LivePage;
    onServer(
      model,
      pageDelete(
        't-delete',
        'page-b',
        expected: model.server.rows.strategy.revision,
      ),
    );
    model.recordHistory();
    expect(revisionOfRow(model.server.rows.page('page-b')!), renamed.revision);
    expect(
      model.history[(
        const PageTarget('page-b'),
        createdAtOf(renamed),
        renamed.revision,
      )],
      rowDigest(renamed),
    );
  });
}
