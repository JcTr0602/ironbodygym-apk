/// 1.49 (A4A-23 CRÍTICA + A4A-24, clase F1F-12): las
/// superficies del canal nativo que la 1.48 no acotó.
///
/// `descargaNativaEstado` invocaba el canal SIN timeout:
/// una llamada colgada aparcaba el sondeo de la descarga
/// y la espera de parada (esperarParadaNativa comprueba
/// su cota solo DESPUÉS de que estado() retorna) para
/// siempre — actualización inoperante hasta matar el
/// proceso. La misma clase quedaba en puedeInstalar,
/// abrirAjustes, instalarApk, pausar/cancelar y
/// cancelarAplicacion.
///
/// Contrato probado: con un canal que NO contesta jamás,
/// cada superficie degrada a su valor seguro de siempre
/// dentro de la cota, como ante un error del canal.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/actualizador_nativo.dart';

const _canal = MethodChannel('ironbody_gym/actualizador');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mensajero =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    mensajero.setMockMethodCallHandler(_canal, null);
  });

  /// Un canal mudo: acepta la llamada y no responde
  /// nunca (el lado Kotlin murió sin cerrar el canal).
  void canalMudo() {
    mensajero.setMockMethodCallHandler(_canal, (call) {
      return Completer<Object?>().future;
    });
  }

  ActualizadorNativo nativoCorto() => ActualizadorNativo(
      canal: _canal,
      timeoutCanal: const Duration(milliseconds: 120));

  test('A4A-23: descargaNativaEstado con el canal colgado '
      'degrada a null dentro de la cota', () async {
    canalMudo();
    final sw = Stopwatch()..start();
    expect(await nativoCorto().descargaNativaEstado(), isNull);
    expect(sw.elapsed, lessThan(const Duration(seconds: 5)),
        reason: 'sin cota, esta espera no volvería nunca');
  });

  test('A4A-24: el resto de superficies directas también '
      'degradan dentro de la cota', () async {
    canalMudo();
    final n = nativoCorto();
    expect(await n.puedeInstalarPaquetes(), isTrue,
        reason: 'degrada como «sin canal»');
    expect(await n.abrirAjustesInstalacion(), isFalse);
    expect(await n.instalarApk('/x/app.apk'), isFalse);
    // Pausar/cancelar/cancelarAplicacion: void — lo que
    // se prueba es que VUELVEN (no quedan colgadas).
    await n.descargaNativaPausar();
    await n.descargaNativaCancelar();
    await n.cancelarAplicacion();
  });
}
