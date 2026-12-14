/// Gestión 1.30 · Oleada D2 «Home y sync»: UI130-05
/// (cabecera en dos niveles), UI130-06 (mostrador único
/// y dial de Servicios), UI130-07 (sync en un solo
/// lenguaje), UI130-31 (Hoy por rol), UI130-23
/// (Administración en Hoy + Módulos compacto), UI130-33
/// (buzón: conciliaciones) + GEN-03 (conciliaciones en
/// «Por revisar») + GEN-10 («visto por» en avisos).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/buzon_dueno.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/panel_por_revisar.dart';
import 'package:ironbody_gym/ui/widgets.dart';

void main() {
  group('D2 · UI130-07 mapa de estados del banner (fijado ANTES '
      'de tocar pantallas)', () {
    // Cada foto del motor → su variante de siempre → su nivel
    // nuevo. La tabla es exhaustiva: las 10 variantes (la
    // décima, sinVerificar, la trajo SYNC-12 en la 1.35).
    final casos = <(SyncStatus, VarianteBanner, NivelBanner)>[
      (
        const SyncStatus(phase: SyncPhase.uploading),
        VarianteBanner.enviando,
        NivelBanner.filaNeutra
      ),
      (
        const SyncStatus(phase: SyncPhase.downloading),
        VarianteBanner.descargando,
        NivelBanner.filaNeutra
      ),
      (
        const SyncStatus(phase: SyncPhase.photos),
        VarianteBanner.fotos,
        NivelBanner.filaNeutra
      ),
      (
        const SyncStatus(phase: SyncPhase.error),
        VarianteBanner.error,
        NivelBanner.avisoError
      ),
      (
        const SyncStatus(enLinea: false),
        VarianteBanner.sinConexion,
        NivelBanner.filaNeutra
      ),
      (
        const SyncStatus(pending: 3),
        VarianteBanner.pendientes,
        NivelBanner.filaNeutra
      ),
      (
        const SyncStatus(hayNovedades: true),
        VarianteBanner.novedades,
        NivelBanner.filaNeutra
      ),
      (
        const SyncStatus(),
        VarianteBanner.sinSincronizar,
        NivelBanner.filaNeutra
      ),
      (
        // SYNC-12 (1.35): sync previa con novedades sin
        // verificar (hayNovedades null por defecto).
        SyncStatus(lastOk: DateTime(2026, 11, 8)),
        VarianteBanner.sinVerificar,
        NivelBanner.filaNeutra
      ),
      (
        // «Al día» exige novedades leídas en false — y,
        // desde el mapeo canónico P-GES-12, también la
        // línea LEÍDA (enLinea no nulo): sin línea leída
        // el mismo foto cae en sinVerificar, jamás un
        // verde falso.
        SyncStatus(
            enLinea: true,
            hayNovedades: false,
            lastOk: DateTime(2026, 11, 8)),
        VarianteBanner.alDia,
        NivelBanner.ninguno
      ),
    ];

    test('las 10 variantes caen en su nivel', () {
      expect(casos, hasLength(10));
      for (final (foto, variante, nivel) in casos) {
        expect(varianteBannerDe(foto), variante, reason: '$foto');
        expect(nivelBannerDe(variante), nivel, reason: '$variante');
      }
    });

    test('solo «al día» no ocupa banda y solo el error es aviso '
        'sólido (exhaustivo sobre el enum)', () {
      for (final v in VarianteBanner.values) {
        final n = nivelBannerDe(v);
        if (v == VarianteBanner.alDia) {
          expect(n, NivelBanner.ninguno, reason: '$v');
        } else if (v == VarianteBanner.error) {
          expect(n, NivelBanner.avisoError, reason: '$v');
        } else {
          expect(n, NivelBanner.filaNeutra, reason: '$v');
        }
      }
    });

    test('el color del estado es el token de su familia', () {
      expect(colorEstadoBanner(VarianteBanner.enviando),
          AppColores.alerta);
      expect(colorEstadoBanner(VarianteBanner.descargando),
          AppColores.info);
      expect(colorEstadoBanner(VarianteBanner.fotos), AppColores.info);
      expect(colorEstadoBanner(VarianteBanner.error), AppColores.error);
      expect(colorEstadoBanner(VarianteBanner.sinConexion),
          AppColores.alertaOscuro);
      expect(colorEstadoBanner(VarianteBanner.pendientes),
          AppColores.alerta);
      expect(colorEstadoBanner(VarianteBanner.novedades),
          AppColores.info);
      expect(colorEstadoBanner(VarianteBanner.sinSincronizar),
          AppColores.alertaOscuro);
      // SYNC-12 (1.35): sinVerificar comparte la familia
      // apagada de los «no se sabe» (sinConexion/sinSincronizar).
      expect(colorEstadoBanner(VarianteBanner.sinVerificar),
          AppColores.alertaOscuro);
      expect(colorEstadoBanner(VarianteBanner.alDia), AppColores.exito);
    });
  });

  group('D2 · UI130-33 buzón con cuarta fuente (conciliaciones)', () {
    test('con cero en las cuatro fuentes el aviso no existe', () {
      const b = ConteoBuzon();
      expect(b.hay, isFalse);
      expect(b.total, 0);
      expect(b.partes, isEmpty);
    });

    test('solo conciliaciones: el buzón existe con esa parte', () {
      const b = ConteoBuzon(conciliaciones: 1);
      expect(b.hay, isTrue);
      expect(b.total, 1);
      expect(b.partes, hasLength(1));
      expect(b.partes.single.destino, DestinoBuzon.conciliaciones);
      expect(b.partes.single.texto, '1 transferencia por comprobar');
    });

    test('la parte de conciliaciones va AL FINAL, tras rellenos, '
        'con su gramática', () {
      const b = ConteoBuzon(
          reservas: 1, adelantos: 1, rellenos: 1, conciliaciones: 2);
      expect(b.total, 5);
      expect(
          b.partes.map((p) => p.destino),
          [
            DestinoBuzon.reservas,
            DestinoBuzon.adelantos,
            DestinoBuzon.rellenos,
            DestinoBuzon.conciliaciones,
          ]);
      expect(b.partes.last.texto, '2 transferencias por comprobar');
      expect(
          b.textoCompleto,
          '1 reserva por responder · 1 solicitud de adelanto · '
          '1 solicitud de relleno · 2 transferencias por comprobar');
    });

    test('Home lee la cuarta fuente del servicio de conciliación '
        'y abre su pantalla (fuente)', () {
      final home = File('lib/ui/home.dart').readAsStringSync();
      expect(home, contains('ConciliacionService.instance'));
      expect(home, contains('conteoPorComprobar()'));
      expect(home, contains('DestinoBuzon.conciliaciones'));
      expect(home, contains('const ConciliacionScreen()'));
    });
  });

  group('D2 · GEN-03 conciliaciones en «Por revisar» de Caja', () {
    test('con conteo > 0 nace UN ítem de Caja a Conciliación', () {
      final items = pendientesPorModulo(
          const FotoPendientesModulos(conciliacionesPorComprobar: 3));
      final caja = items[ModuloPanel.caja]!;
      expect(caja, hasLength(1));
      expect(caja.single.destino, DestinoPorRevisar.conciliaciones);
      expect(caja.single.titulo, 'Transferencias por comprobar');
      expect(caja.single.detalle,
          '3 transferencias esperando tu comprobación');
    });

    test('singular con 1 y ningún ítem con 0', () {
      final uno = pendientesPorModulo(
          const FotoPendientesModulos(conciliacionesPorComprobar: 1));
      expect(uno[ModuloPanel.caja]!.single.detalle,
          '1 transferencia esperando tu comprobación');
      final cero = pendientesPorModulo(const FotoPendientesModulos());
      expect(cero[ModuloPanel.caja], isEmpty);
    });

    test('el ítem convive con las liquidaciones sin pisarlas', () {
      final items = pendientesPorModulo(const FotoPendientesModulos(
        pendientesLiquidar: [(nombre: 'Duany', total: 500.0)],
        conciliacionesPorComprobar: 2,
      ));
      final caja = items[ModuloPanel.caja]!;
      expect(caja, hasLength(2));
      expect(caja.first.destino, DestinoPorRevisar.liquidacion);
      expect(caja.last.destino, DestinoPorRevisar.conciliaciones);
    });
  });
  group('UI130-05 · la cabecera (en la 1.32: CabeceraMarco)', () {
    // La cabecera de dos niveles de Home se jubiló con el
    // marco persistente: sus contratos viven en marco.dart.
    final marco = File('lib/ui/marco.dart').readAsStringSync();
    final home = File('lib/ui/home.dart').readAsStringSync();

    test('la fila de estado lleva la píldora a lo ancho', () {
      // 1.35 (CAMPO-4 + M-6): la píldora a lo ancho se
      // jubiló — el estado de sync es UN icono junto a la
      // lupa (IconoSyncCabecera, key marco-pildora) en la
      // fila única de la cabecera. El contrato que se
      // conserva: una sola señal de sync en la cabecera y
      // la cabecera vieja de home no vuelve.
      expect(marco.contains('IconoSyncCabecera('), isTrue,
          reason: 'el icono de sync vive en la cabecera');
      expect(marco.contains("ValueKey('marco-pildora')"), isTrue,
          reason: 'la señal de sync conserva su clave');
      expect(marco.contains('anchoCompleto: true'), isFalse,
          reason: 'fuera la píldora a lo ancho (CAMPO-4)');
      expect(home.contains('Widget _cabecera()'), isFalse,
          reason: 'la cabecera vieja no vuelve');
    });

    test('el botón-icono de sync separado desaparece', () {
      expect(home.contains('_BotonSyncCabecera'), isFalse,
          reason: 'UI130-07: una sola señal de sync en la '
              'cabecera (desde 1.35, el IconoSyncCabecera)');
      expect(marco.contains('_BotonSyncCabecera'), isFalse);
    });

    test('Ayuda y Tema viven en el menú del perfil', () {
      expect(marco.contains('PopupMenuButton<String>'), isTrue);
      // 1.33 (diseño): los ítems ya no son Text pelados:
      // los construye _filaMenu (icono en chip + Text con
      // su parámetro «texto»); el contrato es el destino
      // con su etiqueta legible, no la forma vieja.
      expect(RegExp(r'Text\(\s+texto,').hasMatch(marco), isTrue,
          reason: '_filaMenu pinta su etiqueta con Text');
      expect(marco.contains("value: 'ayuda'"), isTrue);
      expect(marco.contains("'Ayuda'"), isTrue);
      expect(marco.contains("value: 'tema'"), isTrue);
      // 1.48 (F2S-19): el control de luz se llama como
      // el interruptor de la cabecera — «Modo Sol» (el
      // valor de acción 'tema' no cambia).
      expect(marco.contains("'Modo Sol'"), isTrue);
      // El despacho vive en Home (_accionPerfilMarco).
      final menu = home.substring(
          home.indexOf('void _accionPerfilMarco'),
          home.indexOf('/// Compuerta 5'));
      expect(menu.contains("case 'ayuda'"), isTrue);
      expect(menu.contains("case 'tema'"), isTrue);
      expect(menu.contains('ThemeController.ciclo()'), isTrue);
    });

    test('el destino Ajustes se dice en palabras en el menú', () {
      // La insignia de engranaje sobre el logo (1.30) se
      // funde en la etiqueta del ítem: el destino se LEE.
      // 1.33 (diseño): la etiqueta llega vía _filaMenu.
      expect(marco.contains("value: 'perfil'"), isTrue);
      expect(marco.contains("'Mi perfil y ajustes'"), isTrue);
      final menu = home.substring(
          home.indexOf('void _accionPerfilMarco'),
          home.indexOf('/// Compuerta 5'));
      expect(menu.contains("case 'perfil'"), isTrue);
      expect(menu.contains('AjustesScreen'), isTrue);
    });
  });

  group('UI130-06 · mostrador único (en la 1.32: el Dock)', () {
    final marco = File('lib/ui/marco.dart').readAsStringSync();
    final home = File('lib/ui/home.dart').readAsStringSync();

    test('el Dock no es naranja pleno y conserva las '
        'acciones de membresía', () {
      final dock =
          marco.substring(marco.indexOf('class DockMostrador'));
      expect(dock.contains('backgroundColor: AppColores.naranja'),
          isFalse,
          reason: 'la barra es de superficie; la marca vive '
              'solo en el Cobrar');
      expect(dock.contains('Icons.payments_rounded'), isTrue,
          reason: 'Cobrar sigue en el mostrador');
      expect(dock.contains('Icons.person_add_rounded'), isTrue,
          reason: 'Inscribir sigue en el mostrador');
    });

    test('el dial desaparece entero, jubilado por el Dock', () {
      // UI130-06 lo dejaba solo con Servicios; la 1.32 lo
      // retira: ni la clase ni sus callbacks quedan.
      expect(home.contains('_FabAccionesRapidas'), isFalse);
      expect(marco.contains('_FabAccionesRapidas'), isFalse);
      expect(home.contains('onVenderAgua'), isFalse);
    });

    test('el icono propio de dosis vive en el «Servicio» '
        'del Dock', () {
      final dock =
          marco.substring(marco.indexOf('class DockMostrador'));
      // El icono del «Servicio» es hoy el de la casa
      // (IconosCasa.servicio), no el science suelto.
      expect(dock.contains('IconosCasa.servicio'), isTrue);
      expect(dock.contains("'dock-servicio'"), isTrue);
    });
  });

  group('UI130-31 · Hoy por rol', () {
    final home = File('lib/ui/home.dart').readAsStringSync();

    test('existen las dos vistas y el despacho es por rol', () {
      expect(home.contains('class _VistaHoyDueno'), isTrue);
      expect(home.contains('class _VistaHoyEntrenador'), isTrue);
      expect(home.contains('_VistaHoyDueno('), isTrue);
      expect(home.contains('_VistaHoyEntrenador('), isTrue);
    });

    test('la vista del entrenador NO recibe stock ni saldos',
        () {
      // La zona de CAMPOS Y CONSTRUCTOR: el blindaje es
      // sobre lo que la vista puede recibir, no sobre
      // los comentarios de otras clases del archivo.
      final ini = home.indexOf('class _VistaHoyEntrenador');
      final fin = home.indexOf('List<Widget> secciones(', ini);
      final vista = home.substring(ini, fin).toLowerCase();
      expect(vista.contains('pomo'), isFalse,
          reason: 'blindaje: el entrenador no ve el conteo '
              'de su contenedor de dosis (regla de Servicios)');
      expect(vista.contains('saldo'), isFalse);
      expect(vista.contains('dosis'), isFalse);
    });

    test('el orden del entrenador: su turno/dinero abre y '
        '«Atención hoy» va segunda (F3H-09)', () {
      final ini = home.indexOf('class _VistaHoyEntrenador');
      // La clase cierra el archivo (el ancla vieja, la
      // clase del dial, se jubiló con él en la 1.32).
      final vista = home.substring(ini);
      // 1.49 (F3H-09, reversión X-3 autorizada por Jc):
      // la banda «Mi turno hoy» (slot hoy-finanzas) es
      // el PRIMER bloque del entrenador y «Atención hoy»
      // baja al segundo — el orden viejo (alertas
      // primero) quedó derogado por esa decisión.
      expect(
          vista.indexOf("ValueKey('hoy-finanzas')") <
              vista.indexOf("ValueKey('hoy-alertas')"),
          isTrue,
          reason: 'primero su turno y su dinero (F3H-09)');
    });

    test('el orden del dueño: el dinero abre, «Te '
        'espera» va después y las puertas cierran '
        '(1.41, pieza 5)', () {
      final ini = home.indexOf('class _VistaHoyDueno');
      final fin = home.indexOf('class _VistaHoyEntrenador', ini);
      final vista = home.substring(ini, fin);
      expect(
          vista.contains("ValueKey('hoy-mostrador')"),
          isFalse,
          reason: 'la 1.33 retira la zona del mostrador '
              'rápido de Hoy: la barra «Buscar cliente» era '
              'un resto pre-pilares (la búsqueda vive en el '
              'Pilar Clientes y en la lupa de la cabecera) y '
              'las acciones rápidas viven en el Dock');
      // 1.41 (pieza 5, veredicto de campo de Jc
      // 2026-11-30): la banda del dinero (slot
      // hoy-finanzas) ABRE la portada, el bloque
      // Acción (hoy-accion, «Te espera») va después y
      // la rejilla de puertas (hoy-puertas-slot)
      // cierra. Deroga el orden G-A de la 1.40
      // («primero la mano, después el dinero»),
      // revertido por Jc sobre su captura del
      // Mostrador.
      expect(
          vista.indexOf("ValueKey('hoy-finanzas')") <
              vista.indexOf("ValueKey('hoy-accion')"),
          isTrue,
          reason: '1.41: el dinero abre la portada y '
              '«Te espera» va justo debajo');
      expect(
          vista.indexOf("ValueKey('hoy-accion')") <
              vista.indexOf("ValueKey('hoy-puertas-slot')"),
          isTrue,
          reason: 'las puertas cierran la pila');
      expect(vista.contains("ValueKey('hoy-informe')"),
          isFalse,
          reason: 'la tarjeta del mes se jubiló: sus '
              'filas son el pie de la banda del dinero');
      expect(vista.contains("ValueKey('hoy-pordecidir')"),
          isFalse,
          reason: 'la sección «Por Decidir» como tarjeta '
              'propia se jubiló: vive embebida en el '
              'bloque Acción');
      expect(vista.contains("ValueKey('hoy-alertas')"),
          isFalse,
          reason: 'la sección «Atención hoy» del dueño se '
              'fundió en el bloque Acción (la clave '
              'sobrevive solo en la vista del entrenador)');
      expect(home.contains("ValueKey('hoy-bandeja')"), isTrue,
          reason: 'la fila de la Bandeja de WhatsApp '
              'conserva su clave, ahora como fila del '
              'bloque Acción');
    });

    test('las claves de sección se conservan', () {
      for (final k in [
        'hoy-finanzas',
        'hoy-bandeja',
        'hoy-accion',
        'hoy-vacio',
        'hoy-aire',
        // E3-G: las llaves de la organización nueva.
        'hoy-banda-dinero',
        'hoy-puertas',
        'hoy-puertas-slot',
      ]) {
        expect(home.contains("ValueKey('$k')"), isTrue,
            reason: 'clave $k');
      }
      // Campo 1.35: la clave de la sección «Por Decidir»
      // se jubiló con su tarjeta (la bandeja conserva su
      // GlobalKey de estado, _clavePorDecidir, sin
      // ValueKey de sección). E3-G jubila además la del
      // Buzón como tarjeta (hoy-buzon): el Buzón es una
      // zona del bloque Acción, sin llave de tarjeta.
      expect(home.contains("ValueKey('hoy-pordecidir')"),
          isFalse);
      expect(home.contains("ValueKey('hoy-buzon')"),
          isFalse);
    });
  });

  group('UI130-23 · Administración (en la 1.32: Pilar '
      'Negocio)', () {
    final home = File('lib/ui/home.dart').readAsStringSync();

    test('la tarjeta de Administración sale de Hoy y sus '
        'destinos viven en el Pilar Negocio', () {
      // Veredicto g132: fuera la tarjeta de Hoy; el Panel
      // clásico cuelga de «App y Reglas» del pilar.
      expect(home.contains('_tarjetaAdministracionHoy()'),
          isFalse);
      expect(home.contains("ValueKey('hoy-admin')"), isFalse);
      final pilar =
          File('lib/ui/pilar_negocio.dart').readAsStringSync();
      expect(pilar.contains('AdminScreen'), isTrue,
          reason: 'el Panel clásico sigue a un toque, en '
              'su pilar');
    });

    test('sin rejillas en la cáscara: ni GridView.count ni '
        'la rejilla cerrada de los niveles', () {
      expect(home.contains('GridView.count('), isFalse);
      expect(home.contains('_rejillaCerrada('), isFalse,
          reason: 'la rejilla se jubiló con los niveles; '
              'los pilares no son una rejilla');
    });

    test('Hoy no pinta el bloque de Módulos (y ya no '
        'existe en el archivo)', () {
      expect(home.contains('_gridModulos'), isFalse);
      expect(home.contains('_gridMas'), isFalse);
      expect(home.contains('_selectorNivel'), isFalse);
    });
  });

  group('D2 · GEN-10 «visto por» en avisos', () {
    const avisoTodos = AvisoEntrenador(id: 'a1', titulo: 'T', mensaje: 'M');
    const avisoDuany = AvisoEntrenador(
        id: 'a2',
        titulo: 'T',
        mensaje: 'M',
        destinatarioTelegramId: 969869611);
    const vistoDuany = VistoAviso(
        avisoId: 'a1',
        telegramId: 969869611,
        nombreServidor: 'Duany',
        vistoEn: '2026-11-08T07:42:00');
    const vistoGabriel = VistoAviso(
        avisoId: 'a1',
        telegramId: 1403501391,
        nombreServidor: 'Gabriel',
        vistoEn: '2026-11-08T08:05:00');

    test('fechaVistoCorta formatea la ISO Habana sin convertir', () {
      expect(fechaVistoCorta('2026-11-08T07:42:00'), '8 nov, 07:42');
      expect(fechaVistoCorta('2026-01-31 23:05:11'), '31 ene, 23:05');
      expect(fechaVistoCorta(null), '');
      expect(fechaVistoCorta('basura'), '');
      expect(fechaVistoCorta('2026-13-08T07:42:00'), '');
    });

    test('vistosDeAviso filtra por aviso', () {
      const deOtro = VistoAviso(
          avisoId: 'otro',
          telegramId: 969869611,
          vistoEn: '2026-11-08T07:42:00');
      expect(vistosDeAviso([vistoDuany, deOtro], 'a1'),
          [vistoDuany]);
      expect(vistosDeAviso([vistoDuany], 'a2'), isEmpty);
    });

    test('VistoAviso.fromMirror acepta telegram_id texto y número', () {
      final deTexto = VistoAviso.fromMirror({
        'aviso_id': 'a1',
        'telegram_id': '969869611',
        'nombre': 'Nombre Servidor',
        'visto_en': '2026-11-08T07:42:00',
        'descartado': 1,
      });
      expect(deTexto.telegramId, 969869611);
      expect(deTexto.descartado, isTrue);
      // El nombre visible prefiere el canónico de la siembra.
      expect(deTexto.nombreVisible, 'Duany');
      final deNumero = VistoAviso.fromMirror({
        'aviso_id': 'a1',
        'telegram_id': 1403501391,
        'nombre': 'Gabriel',
        'visto_en': null,
        'descartado': 0,
      });
      expect(deNumero.telegramId, 1403501391);
      expect(deNumero.vistoEn, isNull);
      expect(deNumero.descartado, isFalse);
    });

    test('dirigido: visto con fecha / aún no lo vio', () {
      expect(
          textoVistoPor(avisoDuany, const [
            VistoAviso(
                avisoId: 'a2',
                telegramId: 969869611,
                vistoEn: '2026-11-08T07:42:00')
          ]),
          'Visto por Duany · 8 nov, 07:42');
      expect(textoVistoPor(avisoDuany, const []), 'Aún no lo vio');
      // El visto de OTRO entrenador no cuenta para el dirigido.
      expect(
          textoVistoPor(avisoDuany, const [
            VistoAviso(
                avisoId: 'a2',
                telegramId: 1403501391,
                vistoEn: '2026-11-08T07:42:00')
          ]),
          'Aún no lo vio');
    });

    test('para todos: ambos / falta uno / nadie', () {
      expect(textoVistoPor(avisoTodos, [vistoDuany, vistoGabriel]),
          'Visto por Duany y Gabriel');
      expect(textoVistoPor(avisoTodos, [vistoDuany]),
          'Visto por Duany · falta Gabriel');
      expect(textoVistoPor(avisoTodos, const []),
          'Aún no lo vio nadie');
    });

    test('fuente: espejo, op y pantalla cableados', () {
      final sync = File('lib/sync.dart').readAsStringSync();
      expect(sync.contains("'avisos_vistos': 'sync_avisos_vistos'"),
          isTrue);
      expect(sync.contains("'sync_avisos_vistos': 'avisos_vistos'"),
          isTrue);
      final localdb = File('lib/localdb.dart').readAsStringSync();
      expect(
          localdb
              .contains('CREATE TABLE IF NOT EXISTS avisos_vistos'),
          isTrue);
      expect(localdb.contains("'avisos_vistos',"), isTrue);
      final bloque3 = File('lib/bloque3.dart').readAsStringSync();
      expect(bloque3.contains("kTipoOpMarcarAvisoVisto = "
          "'marcar_aviso_visto'"), isTrue);
      expect(bloque3.contains('tipo: kTipoOpMarcarAvisoVisto'),
          isTrue);
      final tipos =
          File('lib/tipos_operacion.dart').readAsStringSync();
      expect(tipos.contains("'marcar_aviso_visto':"), isTrue);
      final pantalla =
          File('lib/ui/avisos_entrenador.dart').readAsStringSync();
      expect(pantalla.contains('textoVistoPor('), isTrue);
      // 1.49: los vistos se agrupan por aviso AL CARGAR
      // (_vistosPorAviso) y cada tarjeta lee su grupo —
      // ya no se filtra la lista entera por tarjeta.
      expect(pantalla.contains('_vistosPorAviso[a.id]'), isTrue);
      expect(pantalla.contains('agruparVistosPorAviso(vistos)'),
          isTrue);
    });
  });
}
