/// 1.37 · Frente de seguridad — bloqueo por inactividad.
///
/// 137-01 (G06-28, ADJ-18): el bloqueo se anulaba a sí
/// mismo en el retorno. En Android el retorno a primer
/// plano pasa por `inactive` ANTES de `resumed`, y la
/// 1.36 sellaba la actividad en `inactive`: la revisión
/// al volver veía un transcurrido de ~0 y nunca empujaba
/// el PIN. La decisión de sellado vive en la función
/// pura `selloActividadEn` (solo `paused` sella) y aquí
/// se fija su contrato para los cinco estados, más la
/// conducta en la cáscara real: el `inactive` no mueve
/// el sello y el `paused` sí (el sello de salida manda).
///
/// 137-02 (G06-29, ADJ-18): la revisión del bloqueo
/// envolvía todo en un catch vacío — si una lectura
/// lanzaba, no bloqueaba ni dejaba rastro. Fijado aquí
/// con la lectura de minutos dañada a propósito: la
/// revisión de arranque cae en el catch y el respaldo
/// fail-closed empuja la pantalla de bloqueo igual.
///
/// Nota de arnés: el test de cáscara no dispara `resumed`
/// sobre Home a propósito — al volver, Home encadena
/// refrescos que re-emiten el estado del motor
/// (listener de SyncEngine → _cargar → reemitirEstado)
/// y la cadena no asienta contra el servidor muerto del
/// arnés, dejando temporizadores pendientes al verificar
/// invariantes aunque las aserciones pasen (medido con
/// sonda de zona: la sonda de red de SyncEngine renace
/// en cada emisión). El empuje del PIN al volver usa la
/// MISMA `_revisarBloqueo` que el arranque en frío —
/// probada aquí por la vía de arranque — y la mitad que
/// cambiaba con 137-01 (el sello) queda fijada arriba.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/pin_lock.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'jornada_ayudas.dart';

/// PIN 1234 configurado + bloqueo a los 15 min +
/// actividad recién sellada (el arranque no bloquea).
Future<void> _sembrarPinYBloqueo() async {
  final perfil = PerfilService.instance;
  await perfil.setPinHash(await perfil.hashPinNuevo('1234'));
  await perfil.setBloqueoMinutos(15);
  await perfil
      .setUltimaActividad(DateTime.now().millisecondsSinceEpoch);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(jornadaSetUpAll);

  group('137-01 · selloActividadEn (decisión pura)', () {
    test('solo `paused` sella la actividad', () {
      expect(selloActividadEn(AppLifecycleState.paused), isTrue);
      // El del defecto: el retorno pasa por inactive.
      expect(selloActividadEn(AppLifecycleState.inactive), isFalse);
      expect(selloActividadEn(AppLifecycleState.resumed), isFalse);
      expect(selloActividadEn(AppLifecycleState.hidden), isFalse);
      expect(selloActividadEn(AppLifecycleState.detached), isFalse);
    });
  });

  testWidgets(
      '137-01 · en la cáscara: el `inactive` de retorno '
      'no mueve el sello', (tester) async {
    await jornadaPreparar(tester);
    await tester.runAsync(_sembrarPinYBloqueo);
    await jornadaMontarHome(tester);
    expect(find.byType(PinLockScreen), findsNothing,
        reason: 'al abrir, con actividad fresca, no bloquea');

    // El sello que el `paused` dejó al salir hace 1 h.
    final haceUnaHora = DateTime.now()
        .subtract(const Duration(minutes: 60))
        .millisecondsSinceEpoch;
    await tester.runAsync(() async {
      await PerfilService.instance.setUltimaActividad(haceUnaHora);
    });

    // `inactive` (el de retorno, o un diálogo del
    // sistema): el sello NO se renueva — ese era G06-28.
    // (La mitad simétrica — `paused` sella al salir — es
    // el cuerpo de la misma rama de siempre y la fija la
    // decisión pura de arriba; disparar `paused` aquí
    // alargaba el test hasta encender la cadena de
    // emisiones del motor y el cierre no asentaba.)
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await jornadaDrenar(tester, vueltas: 4);
    final sello = await tester.runAsync(
        () => PerfilService.instance.getUltimaActividad());
    expect(sello, haceUnaHora,
        reason: 'el `inactive` no debe renovar el sello');
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      '137-02 · si la revisión de arranque lanza, el '
      'respaldo fail-closed empuja el bloqueo', (tester) async {
    await jornadaPreparar(tester);
    await tester.runAsync(() async {
      await _sembrarPinYBloqueo();
      // Lectura dañada: los minutos guardados como texto
      // hacen lanzar a getInt dentro de _revisarBloqueo.
      final p = await SharedPreferences.getInstance();
      await p.setString('bloqueo_minutos', 'basura');
    });
    await jornadaMontarHome(tester);
    // La revisión de arranque (alAbrir) cae en el catch;
    // el respaldo lee solo el hash y, habiendo PIN,
    // empuja la pantalla de bloqueo en vez de dejar la
    // sesión abierta en silencio.
    await jornadaEsperar(tester, find.byType(PinLockScreen));
    await jornadaCerrarCascara(tester);
  });
}
