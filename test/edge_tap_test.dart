import 'package:codie_reader/features/reader/edge_tap.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> turns;
  late EdgeTapDetector d;
  setUp(() {
    turns = [];
    d = EdgeTapDetector(
      onPrevious: () => turns.add('prev'),
      onNext: () => turns.add('next'),
      onBlockedTap: () => turns.add('clear'),
    );
  });

  test('quick taps on the edges turn pages; the middle does nothing', () async {
    d.down(0.1, 0.5);
    d.up(0.1, 0.5);
    await Future<void>.delayed(const Duration(milliseconds: 260));
    d.down(0.9, 0.5);
    d.up(0.91, 0.5);
    await Future<void>.delayed(const Duration(milliseconds: 260));
    d.down(0.5, 0.5);
    d.up(0.5, 0.5);
    expect(turns, ['prev', 'next']);
  });

  test('swipes, long presses, selections and pinches are ignored', () async {
    d.down(0.9, 0.5);
    d.up(0.6, 0.5); // swipe
    d.down(0.9, 0.5);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    d.up(0.9, 0.5); // long press
    d.down(0.9, 0.5);
    d.cancel(); // second finger
    d.up(0.9, 0.5);
    expect(turns, isEmpty);
  });

  test('a tap while text is selected clears it instead of turning', () {
    d.down(0.9, 0.5);
    d.up(0.9, 0.5, blocked: true);
    d.down(0.9, 0.5);
    d.up(0.5, 0.5, blocked: true); // drag of a selection handle: nothing
    expect(turns, ['clear']);
  });

  test('a touch reported twice turns one page', () {
    d.down(0.9, 0.5);
    d.up(0.9, 0.5);
    d.down(0.9, 0.5);
    d.up(0.9, 0.5);
    expect(turns, ['next']);
  });
}
