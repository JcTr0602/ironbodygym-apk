// F3B-28 (Gestión 1.48, E-F3B-SIS): plantilla de
// lectura en 4 niveles de las pantallas de sistema —
// veredictos puros de Salud, Reparar, Mantenimiento y
// Errores, y la regla de grupos de hallazgos.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/salud_sync.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/panel_resto_sistema.dart';
import 'package:ironbody_gym/ui/plantilla_sistema.dart';
import 'package:ironbody_gym/ui/reparar_sync_screen.dart';
import 'package:ironbody_gym/ui/salud_sync_screen.dart';

SaludSyncDatos _salud({int? pendientes, int? fallidas}) => SaludSyncDatos(
      tablas: const [],
      chequeoEn: null,
      completaEn: null,
      divergentes: 0,
      sinVerificar: const [],
      copiaUltima: null,
      copiaError: '',
      telefonos: const [],
      pendientes: pendientes,
      fallidas: fallidas,
      // Foto completa y leída: sin estos tres, el estado
      // es «sin verificar» por diseño (SYNC-12) y el
      // «al día» del test no existiría.
      trabajoFueraCola: 0,
      fallosFueraCola: 0,
      pendientesRutinariosFueraCola: 0,
    );

void main() {
  group('F3B-28 · Salud: veredicto y siguiente acción salen del mismo estado',
      () {
    test('al día: veredicto de éxito y NINGUNA acción', () {
      final d = _salud(pendientes: 0, fallidas: 0);
      expect(avisoSaludSyncDe(d).tipo, TipoAviso.exito);
      expect(accionSiguienteSaludSync(d), AccionSiguienteSalud.ninguna);
    });
    test('con cambios: la acción es comprobar', () {
      final d = _salud(pendientes: 2, fallidas: 0);
      expect(accionSiguienteSaludSync(d), AccionSiguienteSalud.comprobar);
    });
    test('con fallo: la acción es ir a reparar', () {
      final d = _salud(pendientes: 0, fallidas: 1);
      expect(avisoSaludSyncDe(d).tipo, TipoAviso.error);
      expect(accionSiguienteSaludSync(d), AccionSiguienteSalud.reparar);
    });
    test('sin leer la cola: comprobar, nunca «ninguna»', () {
      final d = _salud(pendientes: null, fallidas: null);
      expect(accionSiguienteSaludSync(d), AccionSiguienteSalud.comprobar);
    });
  });

  group('F3B-28 · Reparar: veredicto en una frase', () {
    test('sin hallazgos no hay frase (manda el «todo en orden»)', () {
      expect(fraseVeredictoReparar(autoReparables: 0, delDueno: 0), isNull);
    });
    test('reparto dicho en llano', () {
      expect(
        fraseVeredictoReparar(autoReparables: 2, delDueno: 1),
        'La revisión encontró 3 cosas por atender: '
        '2 se reparan solas y 1 la decides tú.',
      );
    });
    test('singular correcto', () {
      expect(
        fraseVeredictoReparar(autoReparables: 1, delDueno: 0),
        'La revisión encontró 1 cosa por atender: 1 se repara sola.',
      );
    });
  });

  group('F3B-28 · Errores: veredicto en una frase', () {
    test('cero = orden', () {
      final v = veredictoErroresSync(ops: 0, huerfanas: 0);
      expect(v.tipo, TipoAviso.exito);
      expect(v.texto, contains('Sin errores'));
    });
    test('conteos por gravedad en la frase', () {
      final v = veredictoErroresSync(ops: 2, huerfanas: 1);
      expect(v.tipo, TipoAviso.error);
      expect(v.texto, contains('2 operaciones con error'));
      expect(v.texto, contains('1 foto huérfana'));
    });
  });

  group('F3B-28 · Mantenimiento: veredicto sin afirmar lo no leído', () {
    test('error de lectura se nombra, no se disfraza de cero', () {
      final v = veredictoMantenimiento(pendientes: -1, errorCarga: true);
      expect(v.tipo, TipoAviso.error);
    });
    test('cargando se dice comprobando', () {
      final v = veredictoMantenimiento(pendientes: -1, errorCarga: false);
      expect(v.tipo, TipoAviso.info);
    });
    test('cola vacía = todo subió', () {
      final v = veredictoMantenimiento(pendientes: 0, errorCarga: false);
      expect(v.tipo, TipoAviso.exito);
    });
    test('con pendientes, la frase los cuenta', () {
      final v = veredictoMantenimiento(pendientes: 3, errorCarga: false);
      expect(v.tipo, TipoAviso.aviso);
      expect(v.texto, contains('3 operaciones pendientes'));
    });
  });

  group('F3B-28 · nivel 3: grupo sin datos no se pinta', () {
    test('cero elementos = grupo invisible', () {
      expect(grupoHallazgosVisible(0), isFalse);
      expect(grupoHallazgosVisible(1), isTrue);
    });
  });
}
