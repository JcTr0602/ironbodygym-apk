/// 1.39 (H-09, Argón sobre la 1.38) — la hoja de error de
/// sync de la ficha leía el estado VIVO del motor y su
/// «Reintentar» no cerraba la hoja: si el reintento tenía
/// éxito, el estado quedaba limpio y el build caía al
/// literal por defecto «No se pudo sincronizar» — la hoja
/// seguía abierta afirmando el fallo justo después de
/// sincronizar.
///
/// La corrección juzga el estado con un predicado único
/// (estadoSyncSinErrorHoja): sin ErrorSync y sin aviso
/// corto no hay error que enseñar — tras el reintento la
/// hoja se cierra, y si el estado se limpia por otra vía
/// enseña el éxito. Este test fija el predicado en sus
/// tres formas; el cierre de la hoja cuelga de él.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/ficha.dart';

ErrorSync _error() => const ErrorSync(
      codigo: 'sin_conexion',
      tipo: TipoErrorSync.transitorio,
      mensaje: 'Sin conexión',
      accionTexto: 'Revisa la conexión y reinténtalo.',
      accionBoton: AccionBoton.reintentar,
      datosGuardadosLocalmente: true,
    );

void main() {
  group('H-09 · estadoSyncSinErrorHoja', () {
    test('con ErrorSync vigente: la hoja enseña el error', () {
      final s = SyncStatus(lastError: _error());
      expect(estadoSyncSinErrorHoja(s), isFalse);
    });

    test('con aviso corto vigente: la hoja enseña el aviso', () {
      const s = SyncStatus(avisoSyncCorto: 'Quedan cambios por subir');
      expect(estadoSyncSinErrorHoja(s), isFalse);
    });

    test('estado limpio: no hay error que afirmar', () {
      const s = SyncStatus();
      expect(estadoSyncSinErrorHoja(s), isTrue);
    });

    test('error y aviso a la vez: sigue habiendo error', () {
      final s = SyncStatus(
          lastError: _error(), avisoSyncCorto: 'Quedan cambios por subir');
      expect(estadoSyncSinErrorHoja(s), isFalse);
    });
  });
}
