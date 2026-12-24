import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_model_test.dart' show Model;
import 'cloud_support.dart';

Model addingAPage() {
  final model = Model(2, teammates: false, folding: true)..begin();
  model.edit(
    pageAdd(
      'add',
      'page-3',
      expected: model.client.visible.strategy.revision,
      sortIndex: 2,
    ),
  );
  model.claim();
  return model;
}

(String, List<StrategyOp>, int?) loseTheSend(Model model) {
  final (attempt, owner, ops, basis, _) = model.inFlight.removeAt(0);
  model.apply(
    TransportFailed(attempt, TransportFailure.network, at: model.clock),
    'lost $attempt',
  );
  return (owner, ops, basis);
}

void sendAgain(Model model) {
  model.pass(const Duration(minutes: 1));
  model.claim();
  expect(model.inFlight, hasLength(1));
}

void main() {
  test('a replayed answer to a page add the server applied after the last '
      'list read keeps the page drawn until a read shows it', () {
    final model = addingAPage();
    model.held.add(loseTheSend(model));
    model.arrive(model.server.listed(), 'read strategy', reliable: true);
    sendAgain(model);
    model.deliverHeld();
    expect(model.server.rows.page('page-3'), isA<LivePage>());
    model.deliver(reliable: true);
    expect(model.client.queue.entries, isEmpty);
    expect(model.client.visible.page('page-3'), isA<LivePage>());
    expect(
      model.confirmedStrategy?.revisionOnTheWire,
      model.server.rows.strategy.revision,
    );
  });

  test('an answer completed before a reconnect and delivered after it, which '
      'the queue takes as lost, confirms no strategy revision', () {
    final model = addingAPage();
    final (attempt, owner, ops, basis, _) = model.inFlight.removeAt(0);
    final answer = model.receive(owner, ops, basis)!.single;
    final point = model.stampOfState();
    model.must(
      ConnectionReturned(model.stamps.reconnect()),
      'connection returned',
    );
    model.apply(OpAnswered(attempt, answer, point: point), 'late answer');
    expect(model.client.queue.entry('add'), isNotNull);
    expect(model.confirmedStrategy, isNull);
  });

  test('a replayed answer to a send after a reconnect is stamped on the new '
      'connection, so the queue takes it', () {
    final model = addingAPage();
    final (owner, ops, basis) = loseTheSend(model);
    model.receive(owner, ops, basis);
    model.stampOfState();
    model.must(
      ConnectionReturned(model.stamps.reconnect()),
      'connection returned',
    );
    sendAgain(model);
    model.deliver(reliable: true);
    expect(model.client.queue.entries, isEmpty);
    expect(model.confirmedStrategy, isNotNull);
  });

  test('a late answer to an edit the user has given up confirms no strategy '
      'revision', () {
    final model = addingAPage();
    final (attempt, owner, ops, basis, _) = model.inFlight.single;
    final answer = model.receive(owner, ops, basis)!.single;
    final point = model.stampOfAnsweredBatch();
    loseTheSend(model);
    model.pass(serverRemembersAnswersFor);
    model.apply(const UserUsedCloud('add'), 'user uses the cloud version');
    expect(model.client.queue.entries, isEmpty);
    model.apply(OpAnswered(attempt, answer, point: point), 'late answer');
    expect(model.confirmedStrategy, isNull);
  });
}
