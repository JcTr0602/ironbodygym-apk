/// Gestión 1.50 · Oleada 6B — huecos del clúster A1 (sync).
///
/// Contratos de fuente sobre lib/sync.dart y sus pantallas,
/// con el mismo criterio de la oleada 1 (g150_a1_sync_guardas):
/// las piezas viven dentro del motor monolítico con candado,
/// sesión y red reales; los contratos fijan el sitio exacto,
/// el orden y la forma de cada guarda.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/estado_sync.dart';
import 'package:ironbody_gym/ultimo_sync.dart';

void main() {
  final sync = File('lib/sync.dart').readAsStringSync();

  String cuerpo(String firma, int largo, {String? en}) {
    final fuente = en ?? sync;
    final i = fuente.indexOf(firma);
    expect(i, isNonNegative, reason: 'no se encontró: $firma');
    return fuente.substring(i, i + largo);
  }

  group('A1-26·d · el error lanzado de Reparar viaja traducido, '
      'no crudo', () {
    test('ejecutarReparacion pasa errorLanzado por '
        'mensajeErrorAmable al construir syncError', () {
      final reparar = File('lib/reparar_sync.dart').readAsStringSync();
      expect(reparar, contains('mensajeErrorAmable(errorLanzado)'));
      expect(reparar.contains("syncError: errorLanzado ??"), isFalse,
          reason: 'el syncError crudo ya no viaja verbatim');
    });
  });

  group('A1-15·d · el rol ilegible cuenta como lectura fallida en '
      'la foto de Reparar', () {
    test('el catch de isAdmin llama fallo(rol_admin)', () {
      final reparar = File('lib/reparar_sync.dart').readAsStringSync();
      final i = reparar.indexOf('esAdmin = AuthService().isAdmin;');
      expect(i, isNonNegative);
      final tramo = reparar.substring(i, i + 700);
      expect(tramo, contains("fallo('rol_admin', e);"));
    });
  });

  group('A1-15·c · un fallo local en una tabla del manifiesto no '
      'aborta la pasada', () {
    test('las lecturas por tabla van en try con la tabla a '
        'sinVerificar y continue', () {
      final i = sync.indexOf('Future<int> verificarManifiesto(');
      expect(i, isNonNegative);
      final tramo = sync.substring(i, i + 9500);
      expect(tramo, contains("'manifiesto_lectura_tabla_fallo'"));
      final iFallo = tramo.indexOf("'manifiesto_lectura_tabla_fallo'");
      final tras = tramo.substring(iFallo, iFallo + 400);
      expect(tras, contains('sinVerificar.add(local);'));
      expect(tras, contains('continue;'));
      // La llamada de verificación sigue fuera y después.
      expect(tramo.indexOf('_verificarTablaManifiesto(entry.key'),
          greaterThan(iFallo));
    });
  });

  group('A1-14·c · el corte del manifiesto se consulta dentro '
      'del bucle de buckets', () {
    test('_verificarTablaManifiesto recibe el corte, lo consulta '
        'por bucket y lo propaga en la recursión de saturación', () {
      final c = cuerpo(
          '})> _verificarTablaManifiesto(', 5600);
      expect(c, contains('CorteManifiesto? corte}) async {'));
      expect(c, contains('if (corte?.agotado ?? false) {'));
      expect(c, contains('corte: corte);'));
      expect(sync,
          contains('desdeSeq: desdeSeqF21, corte: corte);'));
    });
  });

  group('A1-25·d · las acciones del diagnóstico no fallan en '
      'silencio', () {
    test('_marcarCorrecto protege el setMeta y _reportarWhatsApp '
        'protege versión y launchUrl, ambos con AppLog', () {
      final diag = File('lib/ui/diagnostico_espejo_card.dart')
          .readAsStringSync();
      expect(diag, contains("'espejo_marcar_correcto_fallo'"));
      expect(diag, contains("'diag_reportar_whatsapp_fallo'"));
    });
  });

  group('A1-24·a · las diferencias de frescura exigen '
      '!isNegative', () {
    test('fotoEstado y _enLineaParaFoto usan el patrón de '
        'syncEsFresca', () {
      expect(sync, contains('final difFoto ='));
      expect(sync, contains('!difFoto.isNegative'));
      expect(sync, contains('final difMemo ='));
      expect(sync, contains('!difMemo.isNegative'));
    });
  });

  group('A1-24·d (1.51) · un registro de sync corrupto tiene '
      'estado PROPIO «Registro no válido»', () {
    test('texto no vacío no parseable clasifica registroInvalido, '
        'distinto de sinRegistro y de sinVerificar', () {
      final e = clasificarSyncTelefono(
        ultimoSyncAt: 'no-es-una-fecha',
        ahoraServidorUtc: DateTime.utc(2026, 12, 13),
        enTurno: true,
      );
      expect(e, EstadoSyncTelefono.registroInvalido);
      expect(e, isNot(EstadoSyncTelefono.sinRegistro));
      expect(e, isNot(EstadoSyncTelefono.sinVerificar));
    });
    test('corrupto clasifica registroInvalido también sin hora '
        'del servidor (el daño del dato manda sobre la medición)',
        () {
      expect(
          clasificarSyncTelefono(
            ultimoSyncAt: '###',
            ahoraServidorUtc: null,
            enTurno: false,
          ),
          EstadoSyncTelefono.registroInvalido);
    });
    test('ausente sigue siendo sinRegistro', () {
      expect(
          clasificarSyncTelefono(
            ultimoSyncAt: null,
            ahoraServidorUtc: DateTime.utc(2026, 12, 13),
            enTurno: true,
          ),
          EstadoSyncTelefono.sinRegistro);
      expect(
          clasificarSyncTelefono(
            ultimoSyncAt: '',
            ahoraServidorUtc: DateTime.utc(2026, 12, 13),
            enTurno: true,
          ),
          EstadoSyncTelefono.sinRegistro);
    });
    test('válido sigue su estado normal (al día / sin verificar)',
        () {
      expect(
          clasificarSyncTelefono(
            ultimoSyncAt: '2026-12-13T10:00:00Z',
            ahoraServidorUtc: DateTime.utc(2026, 12, 13, 11),
            enTurno: true,
          ),
          EstadoSyncTelefono.alDia);
      expect(
          clasificarSyncTelefono(
            ultimoSyncAt: '2026-12-13T10:00:00Z',
            ahoraServidorUtc: null,
            enTurno: true,
          ),
          EstadoSyncTelefono.sinVerificar);
    });
    test('la etiqueta de fila distingue corrupto de ausente', () {
      final ahora = DateTime(2026, 12, 13, 12);
      expect(
          etiquetaUltimoSync(
              {'ultimo_sync_at': 'no-es-una-fecha'}, ahora),
          'Registro no válido');
      expect(etiquetaUltimoSync({'ultimo_sync_at': null}, ahora),
          'Sin registro de sync');
    });
    test('Salud pinta el estado nuevo con su texto propio', () {
      final salud =
          File('lib/ui/salud_sync_screen.dart').readAsStringSync();
      final i = salud.indexOf('String _textoTelefono(');
      expect(i, isNonNegative);
      final tramo = salud.substring(i, i + 700);
      expect(tramo, contains('EstadoSyncTelefono.registroInvalido'));
      expect(tramo, contains("return 'Registro no válido';"));
    });
  });

  group('A1-23·d · «Comprobar ahora» de Salud tiene guarda '
      'síncrona', () {
    test('_comprobarAhora entra con if (_comprobando) return antes '
        'del setState', () {
      final salud =
          File('lib/ui/salud_sync_screen.dart').readAsStringSync();
      final i = salud.indexOf('Future<void> _comprobarAhora() async {');
      final tramo = salud.substring(i, i + 400);
      expect(tramo, contains('if (_comprobando) return;'));
      expect(tramo.indexOf('if (_comprobando) return;'),
          lessThan(tramo.indexOf('setState')));
    });
  });

  group('A1-23·c · el guardado del error por tabla no enmascara '
      'la causa original', () {
    test('los cinco pulls de incidencias guardan su wm_err_ vía '
        '_guardarErrorTablaSeguro', () {
      expect(sync, contains('Future<void> _guardarErrorTablaSeguro('));
      for (final clave in [
        'wm_err_incidencias_tipos',
        'wm_err_incidencias',
        'wm_err_incidencias_comentarios',
        'wm_err_incidencias_fotos',
        'wm_err_incidencias_historial',
      ]) {
        expect(sync, contains("_guardarErrorTablaSeguro('$clave', e);"),
            reason: clave);
      }
    });
  });

  group('A1-22·d · la evaluación del espejo lleva generación y '
      'Reintentar se apaga en curso', () {
    test('_evaluar captura generación y el botón honra '
        '_evaluando', () {
      final diag = File('lib/ui/diagnostico_espejo_card.dart')
          .readAsStringSync();
      expect(diag, contains('final gen = ++_genEvaluar;'));
      expect(diag, contains('gen != _genEvaluar'));
      expect(diag, contains('onPressed: _evaluando ? null : _evaluar,'));
    });
  });

  group('A1-22·c · el pull de incidencias puebla el espejo '
      'también con vRemota < vLocal', () {
    test('la rama de población del espejo es vRemota <= vLocal', () {
      expect(sync,
          contains('} else if (vRemota <= vLocal && local.isNotEmpty) {'));
      expect(sync.contains('vRemota == vLocal && local.isNotEmpty'),
          isFalse);
    });
  });

  group('A1-22·a · la sonda del Foreground Service lleva '
      'timeout', () {
    test('isRunningService se espera con .timeout acotado', () {
      expect(
          sync,
          contains('await FlutterForegroundTask\n'
              '            .isRunningService\n'
              '            .timeout(const Duration(seconds: 5));'));
    });
  });

  group('A1-21·d · el veredicto de rescate usa el testigo '
      'capturado antes de re-evaluar', () {
    test('_sincronizar captura previosAntes antes de _evaluar() y '
        'lo usa en palabraRescate', () {
      final diag = File('lib/ui/diagnostico_espejo_card.dart')
          .readAsStringSync();
      final i = diag.indexOf('Future<void> _sincronizar() async {');
      final tramo = diag.substring(i, i + 4200);
      final iCap = tramo.indexOf('final previosAntes =');
      final iEv = tramo.indexOf('await _evaluar();');
      expect(iCap, isNonNegative);
      expect(iEv, greaterThan(iCap));
      expect(tramo, contains('final previos = previosAntes;'));
    });
  });

  group('A1-21·c · «al día» exige línea leída (regla 10)', () {
    FotoEstadoSync foto({bool? enLinea}) => (
          faseError: false,
          faseEnCurso: false,
          enLinea: enLinea,
          pendientes: 0,
          fueraColaFallos: 0,
          fueraColaRutinarios: 0,
          fueraColaSinLeer: false,
          hayNovedades: false,
          hayAvisoPersistido: false,
          huboSyncBuena: true,
        );
    test('con línea desconocida (null) el veredicto es '
        'sinVerificar, no alDia', () {
      expect(mapearEstadoSync(foto(enLinea: null)).estado,
          EstadoSyncCanonico.sinVerificar);
    });
    test('con línea leída en true el veredicto sigue siendo '
        'alDia', () {
      expect(mapearEstadoSync(foto(enLinea: true)).estado,
          EstadoSyncCanonico.alDia);
    });
  });

  group('A1-19·d · el resumen de la incidencia lee cada campo '
      'tolerante', () {
    test('_resumenPayload no usa casts duros sobre nombre ni '
        'cliente_id', () {
      final inc = File('lib/ui/incidencias_sync.dart').readAsStringSync();
      final i = inc.indexOf('String _resumenPayload(');
      final tramo = inc.substring(i, i + 2400);
      expect(tramo.contains("(p['nombre'] as String?)"), isFalse);
      expect(tramo.contains("(p['cliente_id'] as num?)"), isFalse);
      expect(tramo, contains("p['nombre'] is String"));
      expect(tramo, contains('int.tryParse'));
    });
  });

  group('A1-19·a · aplicarEstadoServidor es transaccional', () {
    test('la aplicación corre en d.transaction con executor en '
        'todas las escrituras', () {
      final c = cuerpo(
          'Future<void> aplicarEstadoServidor(Map<String, dynamic> fila) async {',
          2100);
      expect(c, contains('await d.transaction((txn) async {'));
      expect(c, contains('getAjustes(txn: txn)'));
      expect(c, contains('executor: txn'));
      expect(c, contains('_limpiarMetasActividadNoAdmin(txn: txn)'));
    });
  });

  group('A1-18·d · el diálogo de descarte de Incidencias va '
      'protegido', () {
    test('showDialog de _descartar va en try/catch con AppLog y la '
        'salida normal retira el id', () {
      final inc = File('lib/ui/incidencias_sync.dart').readAsStringSync();
      expect(inc, contains("'descartar_dialogo_fallo'"));
      final i = inc.indexOf('Future<void> _descartar(');
      final tramo = inc.substring(i, i + 2600);
      expect(tramo, contains('try {'));
      expect(tramo, contains('_procesandoIds.remove(idIncD)'));
    });
  });

  group('A1-18·c · _tusOffset descarta la sesión muerta por '
      '400/405', () {
    test('400/405 devuelven -1 (no existe) antes del -2 genérico', () {
      final c = cuerpo('Future<int> _tusOffset(String location) async {',
          900);
      final i400 = c.indexOf('r.statusCode == 400');
      final iMenos2 = c.indexOf('return -2');
      expect(i400, isNonNegative);
      expect(i400, lessThan(iMenos2));
      expect(c, contains('return -1;'));
    });
  });

  group('A1-17·d · Incidencias: _sincronizar con guarda y _cargar '
      'con single-flight y generación', () {
    final inc = File('lib/ui/incidencias_sync.dart').readAsStringSync();
    test('la guarda _sincronizandoInc y el single-flight existen', () {
      expect(inc, contains('if (_sincronizandoInc) return;'));
      expect(inc, contains('_cargaEnVueloInc ??='));
      expect(inc, contains('generacion == _generacionCargaInc'));
    });
  });

  group('A1-16·a · la salida por sesión vencida se coalesce y el '
      'callback va protegido', () {
    test('hay guarda _sesionVencidaEnCurso y el callback '
        'onSessionExpired va en try/catch con AppLog', () {
      expect(sync, contains('bool _sesionVencidaEnCurso = false;'));
      expect(sync, contains('if (_sesionVencidaEnCurso) return;'));
      final i = sync.indexOf('onSessionExpired?.call();');
      final antes = sync.substring(i - 300, i);
      expect(antes, contains('try {'));
      expect(sync, contains("'sesion_vencida_callback_fallo'"));
    });
  });

  group('A1-13·d · la hora de la foto del Centro solo avanza con '
      'la foto completa', () {
    test('_horaFoto se asigna bajo la guarda fallidas == 0', () {
      final centro = File('lib/ui/centro_sync.dart').readAsStringSync();
      expect(centro,
          contains('if (fallidas == 0) _horaFoto = ahoraHabana();'));
      expect(
          RegExp(r'^\s+_horaFoto = ahoraHabana\(\);', multiLine: true)
              .hasMatch(centro),
          isFalse,
          reason: 'la asignación incondicional debe desaparecer');
    });
  });

  group('A1-12·d · el Centro protege los getters de auth y el '
      'reseteo de _sincronizando', () {
    final centro = File('lib/ui/centro_sync.dart').readAsStringSync();
    test('isAdmin se lee dentro de try en _cargarInterno', () {
      final c = cuerpo('Future<void> _cargarInterno() async {', 500,
          en: centro);
      expect(c, contains('try {'));
      expect(c, contains('esAdmin = AuthService().isAdmin;'));
    });
    test('_sincronizarAhora resetea _sincronizando en finally '
        'tras _cargar()', () {
      final i = centro.indexOf('void _sincronizarAhora()');
      final tramo = centro.substring(i, i + 1400);
      final iCargar = tramo.indexOf('await _cargar();');
      final iFinally = tramo.indexOf('} finally {', iCargar - 200);
      expect(iCargar, isNonNegative);
      expect(iFinally, isNonNegative);
      expect(tramo.substring(iFinally, iFinally + 200),
          contains('_sincronizando = false'));
    });
  });

  group('A1-14·d · el detalle de corrida tiene single-flight, '
      'generación y conserva el desglose ante fallo', () {
    final centro = File('lib/ui/centro_sync.dart').readAsStringSync();
    test('la carga del detalle usa _cargaEnVueloDetalle y '
        '_generacionDetalle, y siembra desde el estado visible', () {
      final i = centro.indexOf('class _DetalleCorridaSyncScreenState');
      expect(i, isNonNegative);
      final tramo = centro.substring(i, i + 3200);
      expect(tramo, contains('_cargaEnVueloDetalle ??='));
      expect(tramo, contains('generacion != _generacionDetalle'));
      expect(tramo, contains('var tablas = _tablas;'));
      expect(tramo, contains('var ops = _ops;'));
    });
  });

  group('A1-14·b + A1-16·c · aislamiento por op al aplicar estados', () {
    test('el Paso 1 envuelve _aplicarEstadoServidor en try por op', () {
      expect(sync, contains("'paso1_aplicar_estado_fallo'"));
    });
    test('el cierre desde espejo solo marca cerradas si la '
        'aplicación corrió', () {
      expect(sync, contains("'cierre_espejo_aplicar_fallo'"));
      final i = sync.indexOf("'cierre_espejo_aplicar_fallo'");
      final tramo = sync.substring(i, i + 700);
      expect(tramo, contains('cerradas.add(uuid);'));
    });
    test('_syncOpStatus: uuid tolerante sin cast y try por op', () {
      final c = cuerpo('Future<void> _syncOpStatus() async {', 1600);
      expect(c.contains("o['op_uuid'] as String"), isFalse,
          reason: 'el cast duro debe desaparecer de _syncOpStatus');
      expect(c, contains("'sync_op_status_op_fallo'"));
    });
  });

  group('A1-13·b · la sesión muerta no se traga en la verificación '
      'del Paso 1 ni en el barrido', () {
    test('ambos catches tienen su on SessionExpired con rethrow '
        'antes del catch genérico', () {
      for (final marca in [
        'WARN verificación batch falló',
        'WARN confirmación batch falló',
      ]) {
        final i = sync.indexOf(marca);
        expect(i, isNonNegative, reason: marca);
        final antes = sync.substring(i - 500, i);
        expect(antes, contains('} on SessionExpired {'),
            reason: 'falta el on SessionExpired junto a: $marca');
        expect(antes, contains('rethrow;'));
      }
    });
  });

  group('A1-12·b · un fallo local al marcar enviada no bumpea lo '
      'que el servidor ya aceptó', () {
    test('el lote protege su bucle markOp con try propio y log', () {
      expect(sync, contains("'mark_enviada_lote_fallo'"));
      final i = sync.indexOf("'mark_enviada_lote_fallo'");
      final tramo = sync.substring(i - 700, i);
      expect(tramo, contains('try {'));
      expect(tramo, contains("markOp(op['op_uuid'] as String, 'enviada')"));
    });
    test('el una-por-una protege su markOp con try propio y log', () {
      expect(sync, contains("'mark_enviada_fallo'"));
      final c = cuerpo('Future<int> _uploadUnaPorUna(', 10500);
      expect(c, contains("'mark_enviada_fallo'"));
    });
  });

  group('A1-11·b · la rama 4xx directa revierte el candado del '
      'regalo de cumpleaños', () {
    test('_uploadUnaPorUna llama revertirMetaRegaloCumpleDeOp en su '
        'rama de rechazo 4xx (tres sitios en el motor)', () {
      final c = cuerpo('Future<int> _uploadUnaPorUna(', 10500);
      expect(c, contains('revertirMetaRegaloCumpleDeOp(op)'));
      expect('revertirMetaRegaloCumpleDeOp(op)'.allMatches(sync).length,
          greaterThanOrEqualTo(3),
          reason: 'las dos ramas del servidor + la 4xx directa');
    });
  });

  group('A1-10·b · la prevalidación limpia los efectos antes de '
      'marcar la op corrupta', () {
    test('_limpiarSiMuereEnRevision corre antes del markOp '
        'necesita_revision de la prevalidación', () {
      final i = sync.indexOf('final porEnviarSanos');
      expect(i, isNonNegative);
      final tramo = sync.substring(i, i + 2600);
      final iLimpieza = tramo.indexOf('await _limpiarSiMuereEnRevision(op);');
      final iMark = tramo.indexOf("markOp(op['op_uuid'] as String, "
          "'necesita_revision'");
      expect(iLimpieza, isNonNegative);
      expect(iMark, greaterThan(iLimpieza),
          reason: 'la limpieza va ANTES del marcado terminal');
      expect(tramo, contains("'prevalidacion_limpieza_fallo'"));
    });
  });

  group('A1-05·c · el suplemento no repite el PUT simple ya fallido', () {
    test('subirFotoSuplemento no llama a _subirFotoSimple: el PUT ya '
        'corrió dentro de subirFotoCola', () {
      final c = cuerpo('Future<String?> subirFotoSuplemento(', 2600);
      expect(c, contains('EstadoSubida.permitirFallback'));
      expect(c.contains('_subirFotoSimple('), isFalse,
          reason: 'el PUT simple no se repite fuera de subirFotoCola');
      // Y dentro de subirFotoCola el PUT corre una sola vez.
      final cola = cuerpo('Future<ResultadoSubidaFoto> subirFotoCola(', 5200);
      expect('_subirFotoSimple('.allMatches(cola).length, 1);
    });
  });

  group('A1-03·c · la foto de Salud lee las metas por lote', () {
    final salud = File('lib/salud_sync.dart').readAsStringSync();
    test('cargarSaludSync usa UNA getMetas por tabla con las 8 claves '
        'y ningún getMeta suelto de esas claves en el bucle', () {
      final i = salud.indexOf('Future<SaludSyncDatos> cargarSaludSync()');
      expect(i, isNonNegative);
      final fin = salud.indexOf('SyncEngine.clavesBorrados', i);
      expect(fin, greaterThan(i));
      final tramo = salud.substring(i, fin);
      expect(tramo, contains('await db.getMetas(['));
      for (final clave in [
        'mirror_corruptas_\$t',
        'wm_err_\$t',
        'wm_sinverificar_\$t',
        'wm_\${t}_ausente',
        'wm_\${t}_sin_permiso',
        'manifiesto_tabla_\$t',
      ]) {
        expect(tramo, contains(clave), reason: 'falta la clave $clave');
        expect(tramo.contains("getMeta('$clave')"), isFalse,
            reason: 'queda un getMeta suelto de $clave');
      }
    });
  });

  group('A1-02·b · la purga paga el GET solo si lo local deja pasar', () {
    test('fallidasTabla y countPendingOps se evalúan antes del GET '
        'de re-confirmación de server_seq', () {
      final iPurga = sync.indexOf('if (tablasPurga.contains(tabla)) {');
      expect(iPurga, isNonNegative);
      final tramo = sync.substring(iPurga, iPurga + 2600);
      final iPuertas = tramo.indexOf('fallidasTabla == 0');
      final iGet = tramo.indexOf("rest/v1/sync_estado?id=eq.1");
      expect(iPuertas, isNonNegative,
          reason: 'la puerta local de fallidas debe existir');
      expect(iGet, greaterThan(iPuertas),
          reason: 'el GET va DESPUÉS de las puertas locales');
      // La puerta vieja tras el GET ya no existe.
      expect(tramo.contains('if (fallidasTabla > 0) viable = false;'),
          isFalse);
    });
  });
}
