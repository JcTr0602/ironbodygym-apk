/// CORR-GINT C-19 (residuo de G-INT-07, adjudicación del
/// pase Neon de integración de Gestión): el gancho
/// alCerrarSesion se ESPERA antes del signOut remoto.
///
/// El gancho (instalado por main.dart) desvincula el
/// token push en el servidor y resetea el gobierno
/// nativo CON la sesión aún viva: si el signOut remoto
/// corriera primero, la RPC de desvinculación llegaría
/// sin sesión y la cuenta quedaría vinculada. El hecho
/// ya era cierto (refutación de G-INT-07 contra el
/// código); este contrato de fuente lo fija para que
/// una reordenación futura del cierre lo rompa en test
/// y no en producción. (La vía conductual exigiría
/// inyectar el cliente de Supabase, que AuthService lee
/// de Supabase.instance sin costura: el contrato de
/// fuente es la vía de la casa — precedente B-02.)
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('signOut() captura y espera alCerrarSesion ANTES '
      'de cualquier signOut de Supabase', () {
    final auth = File('lib/auth.dart').readAsStringSync();
    final i = auth.indexOf('Future<void> signOut() async {');
    expect(i, isNonNegative);
    // El cuerpo del método (hasta la siguiente función
    // de nivel de clase documentada tras él).
    final fin = auth.indexOf('/// 1.39 (G12-05, privacidad', i);
    final cuerpo = auth.substring(i, fin > i ? fin : i + 4000);

    final iCaptura = cuerpo.indexOf('final ganchoSalida = alCerrarSesion;');
    final iEspera = cuerpo.indexOf('await ganchoSalida();');
    final iRemoto = cuerpo.indexOf('.signOut()');
    expect(iCaptura, isNonNegative,
        reason: 'el gancho se captura al abrir el cierre');
    expect(iEspera, greaterThan(iCaptura),
        reason: 'el gancho se espera, no se dispara y olvida');
    expect(iRemoto, greaterThan(iEspera),
        reason: 'el signOut remoto va DESPUÉS de esperar '
            'el gancho: la desvinculación push necesita '
            'la sesión viva');
  });
}
