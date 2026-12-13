import 'package:codie_bridge_core/codie_bridge_core.dart' show BridgeSetupCode;
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Scans the setup QR code Codie Bridge shows on the PC. Pops with the
/// code's text, or null if cancelled. Other QR codes are ignored.
class BridgeScanScreen extends StatefulWidget {
  const BridgeScanScreen({super.key});

  @override
  State<BridgeScanScreen> createState() => _BridgeScanScreenState();
}

class _BridgeScanScreenState extends State<BridgeScanScreen> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;
  bool _wrongCode = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null) continue;
      if (raw.startsWith('${BridgeSetupCode.scheme}:')) {
        _done = true;
        Navigator.of(context).pop(raw);
        return;
      }
      if (!_wrongCode) setState(() => _wrongCode = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Scan bridge setup code'),
      ),
      body: Stack(fit: StackFit.expand, children: [
        MobileScanner(
          controller: _controller,
          onDetect: _onDetect,
          errorBuilder: (context, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                error.errorCode == MobileScannerErrorCode.permissionDenied
                    ? 'Camera access is needed to scan the code. Allow it in Android settings, or go back and use '
                        '"Paste code" instead.'
                    : "The camera couldn't start (${error.errorCode.name}). Go back and use \"Paste code\" instead.",
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ),
        ),
        // Viewfinder frame.
        Center(
          child: Container(
            width: 260,
            height: 260,
            decoration: BoxDecoration(
              border: Border.all(color: scheme.primary, width: 4),
              borderRadius: BorderRadius.circular(24),
            ),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: 48,
          child: Text(
            _wrongCode
                ? "That QR code isn't a Codie Bridge setup code."
                : 'On your PC, open Codie Bridge and click "Show setup code".',
            textAlign: TextAlign.center,
            style: TextStyle(color: _wrongCode ? Colors.orangeAccent : Colors.white, fontSize: 16),
          ),
        ),
      ]),
    );
  }
}
