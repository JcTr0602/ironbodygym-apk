/// Autoauditoría 1.22 #2 (2026-11-03) — Gestión en general:
/// sync (fotos/turnos), offline-first (RPC de lectura sin
/// timeout) y dinero (clase N-2 fuera de nómina).
///
///  S1  fotos_cola: la resolución de ids distingue «la lectura
///      FALLÓ» (ok:false → diferir SIN quemar intentos) de «el
///      servidor respondió y aún no hay id» (ok:true → quema
///      según el contrato #8-1). Antes el ok se descartaba y un
///      fallo de red sostenido mandaba la foto a 'error' con el
///      motivo falso «ID de entidad nunca resuelto».
///  S2  fotos_cola.contarPendientesReclamables: el corte por
///      proximo_intento_en se compara contra el INSTANTE REAL,
///      no contra la hora de pared Habana reinterpretada en la
///      zona del teléfono (doctrina AA2 H-1).
///  S3  turno_service: sin op_uuid resuelto NO se marca el flag
///      irreversible turno_id_reconciliado (guarda de fuente: la
///      función exige sesión Supabase y no tiene seam de test).
///  O1  PlusReportesService: las lecturas cortan a los 12 s
///      (fakeAsync con RPC inyectada que nunca responde).
///  O2  Guarda de fuente: cada RPC/SELECT de LECTURA corregida
///      en pantallas y servicios lleva .timeout( (las pantallas
///      no tienen seam de inyección; la guarda impide que el
///      sitio vuelva a quedar sin tope en un refactor).
library;

import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

File? _buscarArchivo(String relativo) {
  var dir = Directory.current;
  while (true) {
    final f = File(p.join(dir.path, relativo));
    if (f.existsSync()) return f;
    final padre = dir.parent;
    if (padre.path == dir.path) return null;
    dir = padre;
  }
}

String _fuente(String relativo) {
  final f = _buscarArchivo(relativo);
  expect(f, isNotNull, reason: 'no se encontró $relativo');
  return f!.readAsStringSync();
}

/// La llamada que empieza en [marca] debe llevar `.timeout(`
/// dentro de los siguientes [ventana] caracteres.
void _exigeTimeout(String fuente, String marca, {int ventana = 420}) {
  final i = fuente.indexOf(marca);
  expect(i, greaterThanOrEqualTo(0), reason: 'marca no hallada: $marca');
  final tramo = fuente.substring(i, (i + ventana).clamp(0, fuente.length));
  expect(tramo, contains('.timeout('),
      reason: 'la lectura «$marca» debe llevar timeout');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('S1 · fotos_cola: lectura de ids sin evidencia no quema', () {
    test('ok:false con ambos ids sin resolver = sin evidencia', () {
      expect(
          lecturaIdsSinEvidencia(
              clienteOk: false,
              suplementoOk: true,
              clienteId: null,
              suplementoId: null),
          isTrue);
      expect(
          lecturaIdsSinEvidencia(
              clienteOk: true,
              suplementoOk: false,
              clienteId: null,
              suplementoId: null),
          isTrue);
    });

    test('ok:true sostenido (aún sin id) NO es falta de evidencia: '
        'manda el contrato #8-1 y sí quema', () {
      expect(
          lecturaIdsSinEvidencia(
              clienteOk: true,
              suplementoOk: true,
              clienteId: null,
              suplementoId: null),
          isFalse);
    });

    test('con un id resuelto la foto procede aunque la otra '
        'lectura haya fallado', () {
      expect(
          lecturaIdsSinEvidencia(
              clienteOk: true,
              suplementoOk: false,
              clienteId: 7,
              suplementoId: null),
          isFalse);
      expect(
          lecturaIdsSinEvidencia(
              clienteOk: false,
              suplementoOk: true,
              clienteId: null,
              suplementoId: 3),
          isFalse);
    });
  });

  group('S2 · contarPendientesReclamables por instante real', () {
    test('una foto con backoff a +30 min no cuenta; una vencida sí',
        () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      final dir = await getDatabasesPath();
      final dbPath = p.join(dir, 'ironbody.db');
      await LocalDb.resetParaTest();
      for (final sufijo in ['', '-wal', '-shm']) {
        try {
          await File('$dbPath$sufijo').delete();
        } catch (_) {}
      }
      await LocalDb.resetParaTest();
      final db = await LocalDb.instance.db;
      final ahora = ahoraHabana();
      Future<void> sembrar(String uuid, DateTime proximo) async {
        await db.insert('fotos_cola', {
          'op_uuid': uuid,
          'tipo': 'display',
          'ruta_local': '/tmp/$uuid.webp',
          'estado': 'pendiente',
          'intentos': 0,
          'proximo_intento_en': isoHabana(proximo),
          'creado_en': isoHabana(ahora),
          'actualizado_en': isoHabana(ahora),
        });
      }

      await sembrar('op-futura', ahora.add(const Duration(minutes: 30)));
      await sembrar('op-vencida', ahora.subtract(const Duration(minutes: 1)));
      final n = await FotosColaService.instance.contarPendientesReclamables();
      expect(n, 1,
          reason: 'solo la vencida por instante real es reclamable; '
              'con el epoch de pared Habana en otra zona, la futura '
              'se contaba o la vencida se perdía por horas');
      await db.close();
    });
  });

  group('S3 · turno_service: sin op_uuid no se marca reconciliado', () {
    test('la rama opUuid == null no escribe el flag', () {
      final fuente = _fuente('lib/turno_service.dart');
      final i = fuente.indexOf('if (opUuid == null)');
      expect(i, greaterThanOrEqualTo(0));
      final tramo =
          fuente.substring(i, (i + 700).clamp(0, fuente.length));
      expect(tramo, isNot(contains("turno_id_reconciliado': 1")),
          reason: 'marcar el flag irreversible sin evidencia del '
              'servidor dejaba el turno con el id local para '
              'siempre si el canónico era otro');
      expect(tramo, contains('continue'));
    });
  });

  group('O1 · PlusReportesService: lecturas con timeout de 12 s', () {
    PlusReportesService svcColgado() => PlusReportesService(
        rpc: (nombre, params) => Completer<dynamic>().future);

    test('pendientes() corta por timeout', () {
      fakeAsync((async) {
        Object? error;
        var termino = false;
        svcColgado().pendientes().then((_) {
          termino = true;
        }, onError: (Object e) {
          error = e;
          termino = true;
        });
        async.elapse(const Duration(seconds: 11));
        expect(termino, isFalse, reason: 'dentro del timeout aún espera');
        async.elapse(const Duration(seconds: 2));
        expect(termino, isTrue, reason: 'el timeout resolvió la espera');
        expect(error, isA<TimeoutException>());
      });
    });

    test('confirmados() corta por timeout en la primera página '
        '(no pagina sobre una RPC colgada)', () {
      fakeAsync((async) {
        Object? error;
        var termino = false;
        svcColgado().confirmados().then((_) {
          termino = true;
        }, onError: (Object e) {
          error = e;
          termino = true;
        });
        async.elapse(const Duration(seconds: 13));
        expect(termino, isTrue);
        expect(error, isA<TimeoutException>());
      });
    });
  });

  group('D1 · guarda de fuente: clase N-2 fuera de nómina', () {
    // Cada validación de monto de dinero corregida exige finitud:
    // double.tryParse acepta 'NaN'/'Infinity' y toda comparación
    // (<= 0, < 0, > esperado) es falsa con NaN, así que el monto
    // llegaba a payloads, config o liquidaciones. Los sitios son
    // widgets sin seam de inyección: la guarda fija el patrón.
    test('liquidaciones y entregas', () {
      expect(_fuente('lib/ui/arqueo.dart'),
          contains('!entregado.isFinite'));
      final prc = _fuente('lib/ui/panel_resto_caja.dart');
      // 1.32 (Oleada 2 F1): la pantalla C1 se retiró y la
      // entrega vive en la hoja única «Liquidar Arqueo»
      // (modo entregaC1): la guarda sigue la validación a
      // su sitio nuevo, como ya hizo con parsePrecioCampo.
      expect(_fuente('lib/ui/hoja_liquidar_arqueo.dart'),
          contains('!entregado.isFinite'),
          reason: 'entrega parcial C1 (hoja única)');
      expect(prc, isNot(contains('class ArqueoEntregaScreen')),
          reason: 'la pantalla C1 ya no existe');
      // 1.25 T99: la validación de los precios del gym se
      // centralizó en parsePrecioCampo (bloque2_resto): la
      // guarda sigue la validación a su sitio nuevo, como
      // ya hizo con config_precios_bancarios.
      expect(prc, contains('parsePrecioCampo'),
          reason: 'precios del gym: la pantalla usa la pura');
      expect(_fuente('lib/bloque2_resto.dart'),
          contains('!v.isFinite'),
          reason: 'precios del gym: finitud en parsePrecioCampo');
    });

    test('configuración y gastos del dueño', () {
      final adm = _fuente('lib/ui/admin.dart');
      expect('!monto.isFinite'.allMatches(adm).length,
          greaterThanOrEqualTo(2),
          reason: 'tipos de pago (×2) y gasto');
      // 1.23 B3 Paso 3: la config de precios se extrajo de
      // admin.dart a config_precios_bancarios.dart; la guarda
      // sigue la validación a su archivo nuevo.
      // 1.42 (X5): la validación de los montos de
      // configuración vive en parsearMontoTeclado
      // (lib/negocio.dart): la guarda sigue la finitud a
      // esa función única.
      // P-GES-94: config_precios_bancarios ya NO parsea
      // montos (parsearCambiosMontos/ConErrores retiradas
      // por muertas; la vía real es el Centro de Precios),
      // así que la antigua guarda sobre ese archivo salió
      // con ellas.
      expect(_fuente('lib/negocio.dart'),
          contains('!v.isFinite'),
          reason: 'montos de configuración: Infinity es > 0');
      expect(_fuente('lib/ui/centro_compras.dart'),
          contains('!monto.isFinite'));
    });

    test('ventas y catálogo de suplementos', () {
      final vs = _fuente('lib/ui/venta_suplemento.dart');
      // 1.49 (A8d-10): las dos rutas de venta comparten
      // UN validador (stock/precio/tasa): la finitud del
      // precio vive una sola vez en _validarStockPrecioTasa
      // y AMBOS flujos lo llaman. Se fija eso.
      expect('!precio.isFinite'.allMatches(vs).length, 2,
          reason: 'la finitud del precio vive en el '
              'validador único compartido y en el enumerador '
              'de problemas corregibles de la misma pantalla '
              '(1.53), que repite la condición para LISTAR el '
              'problema sin bloquear; las dos rutas de venta '
              'siguen pasando por el validador');
      expect('_validarStockPrecioTasa();'.allMatches(vs).length,
          greaterThanOrEqualTo(2),
          reason: 'las dos rutas de venta validan el precio '
              'vía el validador compartido');
      final iTasa = vs.indexOf('get _tasaUsd');
      // DIN2-4-01 alargó el comentario de la fuente del
      // valor: la ventana sube a 900, misma aserción.
      expect(
          vs.substring(iTasa, (iTasa + 900).clamp(0, vs.length)),
          contains('isFinite'),
          reason: 'la tasa se normaliza a null si no es finita');
      final ds = _fuente('lib/ui/detalle_suplemento.dart');
      final iPv = ds.indexOf('get _precioVenta');
      expect(ds.substring(iPv, (iPv + 400).clamp(0, ds.length)),
          contains('isFinite'));
      final sup = _fuente('lib/ui/suplementos.dart');
      expect(sup, contains('!precio.isFinite'));
      expect(sup, contains('Revisa el costo'),
          reason: 'D2-07 endureció el costo: texto no vacío no '
              'interpretable o no finito es ERROR (doctrina '
              'v1.4.3), no «sin costo» en silencio');
    });

    test('inscripción, servicios y tarifas especiales', () {
      // Fusión 1.39: la validación N-2 de la inscripción se
      // centralizó en parseMontoEditable (oleada Nº17
      // G2-04, negocio.dart) y la guarda la sigue a su
      // sitio nuevo, como ya hizo con parsePrecioCampo y
      // con la hoja única de arqueo. La protección no se
      // perdió: parseMontoEditable devuelve null ante
      // NaN/Infinity y ambos sitios de inscribir.dart
      // caen a «no válido» con ese null.
      final neg = _fuente('lib/negocio.dart');
      final iPme = neg.indexOf('double? parseMontoEditable');
      expect(neg.substring(iPme, (iPme + 600).clamp(0, neg.length)),
          contains('!v.isFinite'),
          reason: 'finitud N-2 en parseMontoEditable');
      expect(_fuente('lib/ui/inscribir.dart'),
          contains('parseMontoEditable'),
          reason: 'la inscripción usa el parseo centralizado');
      final sa = _fuente('lib/ui/servicios_admin.dart');
      // 1.31 (Mejoras): el guardado de precios/comisión se
      // mudó a su pantalla propia; la guarda N-2 lo sigue
      // donde vive. El costo (botes/agua) sigue en Inventario.
      final sp = _fuente('lib/ui/servicios_precios.dart');
      expect(sp, contains('valorCrudo'));
      expect(sp, contains('comisionCruda'));
      // El costo de botes/agua se parsea hoy DENTRO de
      // sus diálogos (A8b-15) con la variable `costo` y su
      // finitud en línea: el nombre costoCrudo salió con
      // aquella mudanza; la guarda N-2 sigue al chequeo.
      expect(sa, contains('!costo.isFinite'),
          reason: 'finitud N-2 del costo en sus diálogos');
      final te = _fuente('lib/ui/tarifas_especiales.dart');
      final iPm = te.indexOf('double? _parseMonto');
      // Fusión 1.39 (misma costura que arriba): _parseMonto
      // delega en parseMontoEditable (Nº17 G2-04), cuya
      // finitud ya fija la aserción sobre negocio.dart.
      expect(te.substring(iPm, (iPm + 900).clamp(0, te.length)),
          contains('parseMontoEditable'),
          reason: '_parseMonto delega en el parseo de la '
              'casa, que es el punto único de las tarifas');
    });
  });

  group('O2 · guarda de fuente: lecturas RPC con timeout', () {
    test('servicios y login/perfil', () {
      _exigeTimeout(
          _fuente('lib/permisos_entrenador.dart'), "'obtener_mis_permisos'");
      // La marca es la LECTURA (select): el upsert de la misma
      // tabla es una escritura y va sin timeout a propósito.
      _exigeTimeout(_fuente('lib/perfil.dart'), ".select('movil, carnet')",
          ventana: 500);
    });

    test('pantallas con datos locales bloqueadas por la RPC', () {
      _exigeTimeout(_fuente('lib/ui/estado_cuenta.dart'),
          "'cliente_plus_residual_staff'",
          ventana: 500);
      _exigeTimeout(_fuente('lib/ui/pestana_progreso.dart'),
          "'listar_mediciones_cliente'",
          ventana: 500);
    });

    test('pantallas de solo servidor: error con salida, no spinner', () {
      _exigeTimeout(
          _fuente('lib/ui/ficha_acceso.dart'), "'detalle_acceso_cliente'",
          ventana: 500);
      _exigeTimeout(_fuente('lib/ui/estadisticas_adopcion.dart'),
          "'estadisticas_adopcion'");
      _exigeTimeout(_fuente('lib/ui/vista_previa_cliente.dart'),
          "'preview_datos_cliente'",
          ventana: 500);
      _exigeTimeout(_fuente('lib/ui/editor_plan_nutricional.dart'),
          "'obtener_plan_cliente'",
          ventana: 500);
      _exigeTimeout(
          _fuente('lib/ui/foto_personal_ficha.dart'), "'admin_foto_personal_de'",
          ventana: 500);
    });

    test('control de acceso, horarios, campaña y panel de permisos', () {
      final ca = _fuente('lib/ui/control_acceso.dart');
      _exigeTimeout(ca, "'clientes_sin_acceso'");
      _exigeTimeout(ca, "'listar_auditoria_accesos'", ventana: 500);
      final hg = _fuente('lib/ui/horario_gym.dart');
      // Las DOS lecturas de obtener_horarios (función canónica y
      // _cargar de la pantalla) llevan timeout.
      var desde = 0;
      var halladas = 0;
      while (true) {
        final i = hg.indexOf("'obtener_horarios'", desde);
        if (i < 0) break;
        halladas++;
        final tramo =
            hg.substring(i, (i + 200).clamp(0, hg.length));
        expect(tramo, contains('.timeout('),
            reason: 'obtener_horarios #${halladas} sin timeout');
        desde = i + 1;
      }
      // La lectura se unificó en la función canónica:
      // queda UNA llamada a la RPC (la pantalla la
      // consume), con su timeout — antes había dos
      // copias (canónica y _cargar) y el pin exigía el
      // timeout en ambas.
      expect(halladas, 1);
      _exigeTimeout(
          _fuente('lib/ui/campana_wa.dart'), "'clientes_sin_acceso'");
      final pp = _fuente('lib/ui/panel_permisos.dart');
      _exigeTimeout(pp, ".from('entrenadores_autorizados')",
          ventana: 500);
      // La relectura de verificación también es lectura.
      final j = pp.indexOf(".select('activo, permisos')");
      expect(j, greaterThanOrEqualTo(0));
      expect(pp.substring(j, (j + 500).clamp(0, pp.length)),
          contains('.timeout('));
    });
  });
}
