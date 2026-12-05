@Tags(['stress'])
library;

import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_account_cases.dart' as account;
import 'cloud_store_budget_cases.dart' as budget;
import 'cloud_store_cost_cases.dart' as cost;
import 'cloud_store_pictures_role_cases.dart' as pictures;
import 'cloud_store_cases.dart' as store;

void main() {
  late bool checked;
  setUpAll(() {
    checked = shownTakesChecked;
    shownTakesChecked = false;
  });
  tearDownAll(() => shownTakesChecked = checked);

  group('with the checked recount off', () {
    group('account', account.main);
    group('budget', budget.main);
    group('cost', cost.main);
    group('pictures', pictures.main);
    group('store', store.main);
  });
}
