// Crypto support (top of Settings since 2026-12-20): the four wallets are the owner's own
// Binance deposit addresses, each verified on 2026-12-16 by decoding
// the QR in his screenshot and matching it to the printed address
// character for character. These tests pin the addresses, networks
// and QR matrix shape so a stray edit cannot silently redirect
// support, and drive the picker / copy / warning in the real screen.
import 'package:anivio/data/support_wallets.dart';
import 'package:anivio/screens/support_reference.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('wallets', () {
    test('addresses and networks are exactly the verified ones', () {
      expect(
        anivioSupportWallets.map((w) => (w.symbol, w.network, w.address)),
        [
          ('USDT', 'Tron (TRC20)', 'TTcSokc5zji6wjaTJ4eg7SFFCYK4uc1ATN'),
          ('BTC', 'Bitcoin', '13QHLxH4rTvASojRjUGBcQb43eG4u3yf5c'),
          (
            'ETH',
            'Ethereum (ERC20)',
            '0x53391c89e2b54dfb4c2e5248319b63e61631f860',
          ),
          (
            'USDC',
            'Solana (SOL)',
            'FhAH2ypXJoi6cN2ifouLLz7cE1QnM2jR4tLSQqzk6FHw',
          ),
        ],
      );
    });

    test('QR matrices are square, binary, with finder patterns', () {
      const sizes = {'USDT': 29, 'BTC': 29, 'ETH': 29, 'USDC': 33};
      for (final w in anivioSupportWallets) {
        final n = sizes[w.symbol]!;
        expect(w.qrRows, hasLength(n), reason: w.symbol);
        for (final row in w.qrRows) {
          expect(row, hasLength(n), reason: w.symbol);
          expect(row, matches(RegExp(r'^[01]+$')), reason: w.symbol);
        }
        // The three finder squares every QR scanner looks for.
        expect(w.qrRows.first.substring(0, 7), '1111111', reason: w.symbol);
        expect(w.qrRows.first.substring(n - 7), '1111111', reason: w.symbol);
        expect(w.qrRows[n - 1].substring(0, 7), '1111111', reason: w.symbol);
        expect(w.qrRows[1][0], '1', reason: w.symbol);
        expect(w.qrRows[1][1], '0', reason: w.symbol);
      }
    });
  });

  group('support screen (top of Settings, moved from About 2026-12-20)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('no «قريباً»: picker, QR wallet, network warning', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: ReferenceSupportScreen()),
      );
      await tester.pump();
      expect(find.text('قريباً'), findsNothing);
      expect(find.text('اختياري'), findsOneWidget);
      await tester.ensureVisible(find.text('الدعم بالعملات الرقمية'));
      await tester.pump();
      // USDT / Tron (TRC20) is the default wallet.
      expect(find.text('TTcSokc5zji6wjaTJ4eg7SFFCYK4uc1ATN'), findsOneWidget);
      expect(find.text('الشبكة: \u2066Tron (TRC20)\u2069 بس'), findsOneWidget);
      expect(
        find.textContaining(
          'ابعت \u2066USDT\u2069 عبر شبكة \u2066Tron\u00A0(TRC20)\u2069 بس',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('شبكة غلط'), findsOneWidget);
      for (final symbol in ['USDT', 'BTC', 'ETH', 'USDC']) {
        expect(find.text(symbol), findsWidgets, reason: symbol);
      }
    });

    testWidgets('each coin chip swaps address, network and warning', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: ReferenceSupportScreen()),
      );
      await tester.pump();
      await tester.ensureVisible(find.text('الدعم بالعملات الرقمية'));
      await tester.pump();
      for (final w in anivioSupportWallets.skip(1)) {
        await tester.tap(find.text(w.symbol).first);
        await tester.pump();
        expect(find.text(w.address), findsOneWidget, reason: w.symbol);
        expect(
          find.text('الشبكة: \u2066${w.network}\u2069 بس'),
          findsOneWidget,
          reason: w.symbol,
        );
        expect(
          find.textContaining(
            'ابعت \u2066${w.symbol}\u2069 عبر شبكة \u2066${w.network.replaceAll(' ', '\u00A0')}\u2069 بس',
          ),
          findsOneWidget,
          reason: w.symbol,
        );
      }
    });

    testWidgets('copy button copies the shown address and confirms', (
      tester,
    ) async {
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        const MaterialApp(home: ReferenceSupportScreen()),
      );
      await tester.pump();
      await tester.ensureVisible(find.text('انسخ العنوان'));
      await tester.pump();
      await tester.tap(find.text('انسخ العنوان'));
      await tester.pump();
      expect(clipboard, 'TTcSokc5zji6wjaTJ4eg7SFFCYK4uc1ATN');
      expect(find.text('اننسخ العنوان'), findsOneWidget);
      // The confirmation clears itself; no stuck state.
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('انسخ العنوان'), findsOneWidget);
    });
  });
}
