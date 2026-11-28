import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../auth.dart';
import '../localdb.dart';
import '../adelantos.dart';
import '../negocio.dart';
import '../nomina_bonos.dart';
import '../nomina_calc.dart';
import '../nomina_foto.dart';
import '../nomina_precalc.dart';
import '../perfil.dart';
import '../permisos_entrenador.dart';
import '../servicios.dart' as servicios_lib;
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'cierre_mes.dart';
import 'cierre_nomina_imagen.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'hoja_accion.dart';
import 'mi_nomina.dart';
import 'skeleton.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// v1.3.7 (Fase A, 6.1): pre-cálculo de nómina mensual.
/// v1.3.9 Sprint 3 (#8): + bono manual editable por el dueño.
/// Fórmula (Jc): (clientes que pagaron el mes) × 150 CUP + bono manual.
/// El dueño ve todo; el entrenador ve su tarjeta en el Home.
class NominaScreen extends StatefulWidget {
  /// 1.32 «Mostrador Táctico»: embebida = pestaña «Nómina y
  /// Mes» del Pilar 4 (sin su AppBar). Lee la foto sellada
  /// igual que siempre: el cálculo no se retoca.
  final bool embebida;
  const NominaScreen({super.key, this.embebida = false});

  @override
  State<NominaScreen> createState() => _NominaScreenState();
}

class _NominaScreenState extends State<NominaScreen> {
  bool _cargando = true;
  // (1.36 H-A2 136-802) triestado de carga: el fallo se pinta
  // con EstadoError y reintento, nunca como nómina vacía sana.
  String? _errorCarga;
  // Pasada 2 de Argón (1.20): candado de las acciones de
  // dinero de esta pantalla (bono, tarifa) contra doble toque.
  bool _operando = false;
  // 1.36 H-B3 (136-801): el guardado de la tarifa enseña
  // su estado en el botón (antes solo bloqueaba en
  // silencio vía _operando).
  bool _guardandoTarifa = false;
  int _clientesPagados = 0;
  // v1.4.0: sello del pre-cálculo ("Actualizado: ...").
  String _actualizadoEtiqueta = '';
  String _mesEtiqueta = '';
  // UI136-13: el prefijo YYYY-MM del mes CARGADO en
  // pantalla. Lo fija _cargarDatos y lo consume la foto de
  // cierre (antes la foto lo releía del reloj: cruzar la
  // medianoche del cambio de mes rotulaba los datos del
  // mes saliente con el nombre del entrante).
  String _prefCargado = '';

  /// 1.39 (Argón M5-12): el mes VIGENTE de la pantalla: el
  /// CARGADO, no el del reloj. Varias acciones releían
  /// hoyHabanaIso() y, con la pantalla abierta cruzando el
  /// fin de mes, operaban sobre el mes nuevo contra los
  /// datos del viejo.
  String get _prefVigente => _prefCargado.isNotEmpty
      ? _prefCargado
      : hoyHabanaIso().substring(0, 7);
  // v1.3.9: lista de bonos por entrenador [{id, entrenador, monto, nota}]
  List<Map<String, dynamic>> _bonos = [];
  final _tarifaCtrl = TextEditingController();
  double _tarifa = 150;
  // v1.8.0: comisión por dosis del mes por entrenador (clave
  // 'duany'/'gabriel'; el entrenador además la ve bajo 'mi').
  Map<String, ({int dosis, double total})> _comisionDosis = {};

  // v1.8.0: adelantos — personas (username -> identidad APK),
  // libro del mes en curso por entrenador, eventos completos y
  // si la nómina del mes ya está liquidada para cada uno.
  Map<String, ({String id, int? telegramId, String nombre})>
      _personasAdelantos = {};
  Map<String, MesLibroAdelantos> _libroMes = {};
  Map<String, List<Map<String, dynamic>>> _eventosAdelantos = {};
  Map<String, bool> _nominaLiquidadaMes = {};
  // 1.39 (G-A-26): de las liquidadas, cuáles SOLO constan
  // por la op aún en cola de este teléfono (sin espejo ni
  // op aplicada): su chip se rotula «Marcada como pagada ·
  // se sincronizará», no «✓ nómina pagada».
  Map<String, bool> _nominaPendienteSyncMes = {};
  // 1.32 (H-DIN-1, cerrojo (b)): la foto de liquidación (fila
  // del espejo u op local) de cada entrenador liquidado, para
  // que su tarjeta pinte las cifras CONGELADAS con las que se
  // liquidó y no el cálculo vivo del mes ya cerrado.
  Map<String, Map<String, dynamic>?> _fotosLiquidadas = {};
  // T22 (1.20): confirmación de recepción por entrenador
  // (espejo u op local), para mostrar el acuse al dueño.
  Map<String, Map<String, dynamic>?> _confirmacionMes = {};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _tarifaCtrl.dispose();
    super.dispose();
  }

  // (M2-A A4) generación de carga: dos _cargar solapados (p.
  // ej. pull-to-refresh + retorno de un diálogo) podían
  // terminar fuera de orden y la foto VIEJA pisaba la fresca;
  // solo chequeaba mounted.
  int _genCarga = 0;

  /// 1.34 Campo 2 (P-7): la Nómina gana el gesto de
  /// bajar-para-actualizar (no lo tenía): alcance de
  /// pagos con la regla de Jc (fresco = solo local) y
  /// relectura. El botón ⟳ de la barra hace lo mismo.
  Future<void> _actualizarNomina() async {
    try {
      await refrescoScopeIron('pagos');
    } catch (_) {
      // Sin red: se relee lo local igualmente.
    }
    await _cargar();
  }

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02);
    // solo baja la generación vigente (M2-A A4 intacta).
    try {
      await _cargarDatos(gen);
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // (136-802) y se pinta como error con reintento.
      if (mounted && gen == _genCarga) {
        setState(() => _errorCarga = mensajeErrorAmable(e));
      }
    } finally {
      if (mounted && gen == _genCarga && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos(int gen) async {
    setState(() => _cargando = true);
    final ahora = ahoraHabana();
    final pref = hoyHabanaIso().substring(0, 7); // YYYY-MM
    _prefCargado = pref;
    _mesEtiqueta = _nombreMes(ahora.month);
    // Misma fuente que "Pagos realizados": clientes únicos con pago
    // este mes. v1.4.0: cálculo compartido en NominaCalc (lo usan
    // también el home y el pre-cálculo; no pueden divergir).
    // Primero se sirve la caché del pre-cálculo (apertura instantánea);
    // si su huella quedó vieja, se recalcula en segundo plano y la
    // pantalla se refresca sola cuando termina.
    final cache = await NominaPrecalc.instance.leer(pref);
    final desdeCache = cache != null && cache.fresco;
    // Solo se compone dinero con una base FRESCA: si la caché está
    // vieja se espera el recálculo (asegurar) en vez de mostrar una
    // nómina provisional calculada con la cifra anterior
    // (auditoría del código, terra). Con caché fresca la apertura
    // sigue siendo instantánea, que es el objetivo del pre-cálculo.
    final clientesPagados = desdeCache
        ? cache.clientes
        : await NominaPrecalc.instance.asegurarSeguro(pref);
    // 1.39 (Argón M5-02, BLOQUEANTE): null = la lectura del
    // conteo FALLÓ (no es «nadie pagó»): no se compone
    // ninguna cifra — el error sube a _cargar, que pinta
    // EstadoError con reintento, en vez del «0 clientes ·
    // NETO: 0» mudo de antes.
    if (clientesPagados == null) {
      throw StateError(
          'No se pudo leer el conteo de clientes que pagaron '
          'el mes.');
    }
    if (mounted) {
      // La pantalla pudo cerrarse durante los awaits que
      // siguen: la guarda previa al setState está más abajo
      // (auditoría, terra).
      // Fase A 2026-10-25 (A4) + 1.23 (B3 Paso 3, delta del
      // panel): la migración de bonos legados desde prefs y la
      // lectura del mes viven en nomina_foto.dart
      // (leerBonosMesConMigracion), compartidas con el Panel
      // del dueño — el panel leía los bonos SIN migrar y su
      // neto podía omitir un bono legado que esta pantalla sí
      // incorporaba al abrirla.
      final bonos = await leerBonosMesConMigracion(pref);
      // 1.23 (B3 Paso 3b): el ensamblado de componentes del
      // mes (tarifa, comisiones, personas, libro de adelantos,
      // liquidadas y confirmaciones) vive en nomina_foto.dart,
      // compartido con la tarjeta de nómina del Panel del
      // dueño: una sola foto, dos pantallas. Aquí quedan el
      // conteo del pre-cálculo y el estado de la UI; los bonos
      // llegan de leerBonosMesConMigracion (arriba).
      final foto = await fotoNominaMes(pref);
      // 1.32 (H-DIN-1, cerrojo (b)): la foto de liquidación de
      // cada entrenador liquidado (espejo u op local), leída
      // con la carga para que la tarjeta pinte las cifras
      // congeladas al liquidar.
      final fotosLiq = <String, Map<String, dynamic>?>{};
      for (final e in foto.liquidadas.entries) {
        if (e.value != true) continue;
        final persona = foto.personas[e.key];
        if (persona == null) continue;
        fotosLiq[e.key] =
            await AdelantosService.instance.snapshotNomina(
          pref,
          entrenadorId: persona.id,
          telegramId: persona.telegramId,
        );
      }
      // 1.39 (G-A-26): el respaldo real de cada liquidación
      // (confirmada en el servidor vs solo encolada aquí),
      // para rotular el chip sin afirmar lo no aplicado.
      final pendientesSync = <String, bool>{};
      for (final e in foto.liquidadas.entries) {
        if (e.value != true) continue;
        final persona = foto.personas[e.key];
        if (persona == null) continue;
        pendientesSync[e.key] = await AdelantosService.instance
                .estadoLiquidacionNomina(pref, persona.id) ==
            EstadoLiquidacionNomina.pendienteSync;
      }
      // #7 (Argón nómina): el doble chequeo era redundante.
      // (M2-A A4) y si una carga más nueva ya arrancó, esta
      // foto vieja no pisa su estado.
      if (!mounted || gen != _genCarga) return;
      setState(() {
        _comisionDosis = foto.comisionDosis;
        _personasAdelantos = foto.personas;
        _libroMes = foto.libroMes;
        _eventosAdelantos = foto.eventosPorEnt;
        _nominaLiquidadaMes = foto.liquidadas;
        _nominaPendienteSyncMes = pendientesSync;
        _fotosLiquidadas = fotosLiq;
        _confirmacionMes = foto.confirmaciones;
        _clientesPagados = clientesPagados;
        _bonos = bonos;
        _tarifa = foto.tarifa.toDouble();
        _tarifaCtrl.text = foto.tarifa.toString();
        _actualizadoEtiqueta = _etiquetaActualizado(desdeCache
            ? cache.calculadoEn
            : ahoraHabana().toIso8601String());
        _errorCarga = null;
        _cargando = false;
      });
    }
  }

  /// 1.28 (M3-C3): la foto del cierre de mes como imagen con
  /// marca. Las filas salen del MISMO estado que pinta la
  /// pantalla (la foto única por entrenador: base, bono,
  /// comisión, adelantos, deuda y neto por totalVivo), así
  /// que la imagen nunca discrepa de lo que el dueño está
  /// viendo. Se captura con RepaintBoundary y se comparte
  /// como PNG.
  /// 1.36 CAMPO C-2: con [solo] (la clave del entrenador)
  /// la foto lleva SOLO su fila — misma marca y formato,
  /// el total pasa a ser su neto — para enviársela en
  /// particular sin enseñar el neto del otro (privacidad).
  /// Entradas: el botón «Compartir su foto» de su tarjeta
  /// en esta pantalla y los «Solo <nombre>» de la vista
  /// conjunta. Sin [solo], la conjunta de siempre.
  Future<void> _mostrarFotoCierre({String? solo}) async {
    final base = _clientesPagados * _tarifa;
    final porEnt = <String, FilaCierreNomina>{};
    // Yunque R5-M8-1/M8-6 + UI136-13: el mes de la foto es
    // el mes CARGADO en pantalla (_prefCargado, fijado por
    // _cargarDatos), no el reloj de este instante: cruzar
    // la medianoche del cambio de mes con la pantalla
    // abierta ya no rotula los datos del mes viejo con el
    // nombre del nuevo. (Hasta UI136-13 el código releía
    // el reloj y este comentario decía lo contrario de lo
    // que el código hacía; si aún no cargó nada, manda el
    // reloj.)
    final prefFoto = _prefCargado.isNotEmpty
        ? _prefCargado
        : hoyHabanaIso().substring(0, 7);
    for (final ent in ['duany', 'gabriel']) {
      final persona = _personasAdelantos[ent];
      if (persona == null) continue;
      var bono = _bonoPara(ent);
      var comision = _comisionDosis[ent]?.total ?? 0;
      final libro = _libroMes[ent];
      var adelantos = libro?.adelantos ?? 0;
      var deuda = libro?.deudaEntrante ?? 0;
      final liquidada = _nominaLiquidadaMes[ent] ?? false;
      var baseFila = base;
      var neto = NominaCalc.totalVivo(
        base: base,
        bono: bono,
        comision: comision,
        adelantos: adelantos,
        deudaEntrante: deuda,
      );
      if (liquidada) {
        // Yunque R5-M8-1 (ALTA): un mes ya liquidado manda
        // por su FOTO de liquidación (regla N-5), no por el
        // cálculo vivo: si la tarifa cambió tras liquidar,
        // la imagen ya no dice «✓ Liquidada» con un neto
        // distinto del que se pagó. Sin snapshot legible se
        // conserva el cálculo vivo (no se inventa la foto).
        // 1.32 (H-DIN-1): la extracción pasa por
        // importesDeFotoLiquidacion — una foto que existe
        // pero trae los importes en NULL (las filas legadas
        // del servidor) ya NO se convierte en una foto de
        // ceros con `?? 0`: sin importes no hay foto y manda
        // el cálculo vivo, igual que sin snapshot.
        final snap = await AdelantosService.instance.snapshotNomina(
          prefFoto,
          entrenadorId: persona.id,
          telegramId: persona.telegramId,
        );
        final imp =
            AdelantosService.importesDeFotoLiquidacion(snap);
        if (imp != null) {
          baseFila = imp.base ?? baseFila;
          bono = imp.bonos;
          comision = imp.comisiones;
          adelantos = imp.adelantos;
          deuda = imp.deudaEntrante;
          neto = imp.neto ??
              NominaCalc.totalVivo(
                base: baseFila,
                bono: bono,
                comision: comision,
                adelantos: adelantos,
                deudaEntrante: deuda,
              );
        }
      }
      porEnt[ent] = FilaCierreNomina(
        nombre: persona.nombre,
        base: baseFila,
        bono: bono,
        comision: comision,
        adelantos: adelantos,
        deuda: deuda,
        neto: neto,
        liquidada: liquidada,
        // 1.39 (Argón M5-10): el sello de la imagen honra
        // el estado de sync ya calculado para el mes.
        pendienteSync: _nominaPendienteSyncMes[ent] ?? false,
      );
    }
    // 1.36 CAMPO C-2: la individual se queda con la fila
    // del entrenador pedido; la conjunta, con todas.
    final filas = solo == null
        ? porEnt.values.toList()
        : [if (porEnt[solo] != null) porEnt[solo]!];
    if (filas.isEmpty) {
      if (mounted) {
        mostrarSnack(context, 'Aún no hay nómina que fotografiar.');
      }
      return;
    }
    final ahora = ahoraHabana();
    final mesEtiqueta = '${_nombreMes(int.parse(prefFoto.substring(5, 7)))}'
        ' de ${prefFoto.substring(0, 4)}';
    final boundaryKey = GlobalKey();
    var compartiendoFoto = false;
    // El messenger se captura ANTES del diálogo (el patrón
    // del login): el aviso de fallo al compartir no depende
    // del contexto de la pantalla tras los awaits.
    if (!mounted) return;
    final messengerFoto = ScaffoldMessenger.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(solo == null
            ? 'Foto del cierre de mes'
            : 'Foto de ${filas.first.nombre}'),
        content: SingleChildScrollView(
          child: RepaintBoundary(
            key: boundaryKey,
            child: ImagenCierreNomina(
              mesEtiqueta: mesEtiqueta,
              filas: filas,
              individual: solo != null,
              generadoEtiqueta: 'Generada el ${ahora.day} de '
                  '${_nombreMes(ahora.month).toLowerCase()} de '
                  '${ahora.year} · Iron Body Gym',
            ),
          ),
        ),
        actions: [
          // 1.36 CAMPO C-2: desde la vista conjunta, saltar
          // a la foto de un solo entrenador sin volver a la
          // pantalla (el otro sitio es su tarjeta).
          if (solo == null)
            for (final e in porEnt.entries)
              TextButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  _mostrarFotoCierre(solo: e.key);
                },
                child: Text('Solo ${e.value.nombre}'),
              ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cerrar'),
          ),
          // Yunque R5-M8-4: guarda anti-doble-toque (el
          // patrón de confirmacion_cobro): dos toques no
          // escriben dos veces sobre el mismo archivo ni
          // abren dos hojas de compartir.
          StatefulBuilder(
            builder: (ctx, setLocal) => FilledButton.icon(
              icon: const Icon(Icons.share_rounded, size: 18),
              label: const Text('Compartir imagen'),
              onPressed: compartiendoFoto
                  ? null
                  : () async {
                      setLocal(() => compartiendoFoto = true);
                      try {
                        final boundary = boundaryKey.currentContext!
                            .findRenderObject() as RenderRepaintBoundary;
                        final imagen =
                            await boundary.toImage(pixelRatio: 3.0);
                        final datos = await imagen.toByteData(
                            format: ui.ImageByteFormat.png);
                        // R5-M8-5: PNG nulo = error visible,
                        // no retorno mudo.
                        if (datos == null) throw 'sin imagen';
                        final dir = await getTemporaryDirectory();
                        final f = await File(
                                '${dir.path}/cierre_nomina_'
                                '$prefFoto'
                                '${solo == null ? '' : '_$solo'}.png')
                            .writeAsBytes(datos.buffer.asUint8List());
                        await Share.shareXFiles([XFile(f.path)],
                            text: solo == null
                                ? 'Cierre de nómina · $mesEtiqueta · '
                                    'Iron Body Gym\n'
                                    // R5-M8-3: es un mensaje que
                                    // compone el sistema: lleva la
                                    // línea oficial de cierre.
                                    '$lineaMensajeAutomatico'
                                : 'Cierre de nómina de '
                                    '${filas.first.nombre} · '
                                    '$mesEtiqueta · Iron Body Gym\n'
                                    '$lineaMensajeAutomatico');
                      } catch (_) {
                        mostrarSnackEnMessenger(messengerFoto,
                            'No se pudo compartir la imagen',
                            significado: SignificadoChip.error);
                      } finally {
                        if (ctx.mounted) {
                          setLocal(() => compartiendoFoto = false);
                        }
                      }
                    },
            ),
          ),
        ],
      ),
    );
  }

  /// "20 de octubre, 12:40" a partir de un ISO guardado por el
  /// pre-cálculo. Si el ISO no parsea, devuelve el texto tal cual.
  String _etiquetaActualizado(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return '${d.day} de ${_nombreMes(d.month).toLowerCase()}, $hh:$mm';
  }

  /// Suma solo los bonos generales ('ambos'), contados una vez.
  /// Respaldo defensivo cuando no se puede identificar al entrenador.
  double _bonoSoloAmbos() => NominaCalc.bonoSoloAmbos(_bonos);

  /// Suma de bonos aplicables a un entrenador ('duany' o 'gabriel').
  double _bonoPara(String entrenador) =>
      NominaCalc.bonosPara(_bonos, entrenador);

  /// (1.30 D4 · UI130-12) Guarda el bono que trae la hoja
  /// [HojaAgregarBono] ya validado y capturado por ella (la
  /// captura síncrona anti-doble-toque de la Pasada 2 de
  /// Argón vive ahora en la hoja, dueña de los campos).
  /// Aquí queda la operación, con las mismas guardas
  /// (dueño, _operando, mes liquidado N-6), el mismo
  /// servicio y los mismos mensajes que tenía el
  /// formulario en línea. Devuelve si el bono quedó
  /// agregado, para que la hoja sepa si puede cerrarse.
  Future<bool> _agregarBonoDesdeHoja({
    required String entrenador,
    required double monto,
    required String nota,
  }) async {
    // Ronda 17 M4-H1: agregar bonos es solo del dueño
    // (la UI ya oculta el botón; esto cubre pantalla abierta
    // con cambio de sesión).
    if (!AuthService().isOwner) return false;
    if (_operando) return false;
    _operando = true;
    // Panel Zen pieza 1 (MEDIO): la guarda se libera en
    // finally: si agregar o la relectura lanzan (BD/encolado),
    // _operando no puede quedar pegado bloqueando la pantalla.
    try {
      // Fase A 2026-10-25 (A4): el bono se guarda sincronizado
      // (espejo + op), no en SharedPreferences.
      // 1.39 (Argón M5-12): el mes cargado, no el del reloj.
      final pref = _prefVigente;
      // N-6 (1.22): un mes ya liquidado no admite bonos: el bono
      // descuadraría la foto de liquidación y el Dashboard.
      final objetivosBono = entrenador == 'ambos'
          ? const ['duany', 'gabriel']
          : [entrenador];
      if (objetivosBono.any((c) => _nominaLiquidadaMes[c] == true)) {
        mostrarSnack(context,
            'La nómina de este mes ya está liquidada: no se pueden agregar bonos',
            significado: SignificadoChip.alerta);
        return false;
      }
      await BonosNominaService.instance.agregar(
        mes: pref,
        entrenador: entrenador,
        monto: monto,
        nota: nota,
      );
      final actualizados =
          await BonosNominaService.instance.leerBonos(pref);
      if (!mounted) return false;
      setState(() {
        _bonos = actualizados;
      });
      if (mounted) {
        mostrarSnack(context, 'Bono agregado', significado: SignificadoChip.exito);
      }
      return true;
    } catch (e) {
      // 1.36 H-B3 (136-801): el fallo del servicio se VE
      // (antes subía sin snack y la hoja se cerraba como
      // si el bono hubiera quedado).
      AppLog.error('nomina', 'agregar_bono_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo agregar el bono: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
      return false;
    } finally {
      _operando = false;
    }
  }

  /// (1.30 D4 · UI130-12) Abre la hoja de agregar bono
  /// (patrón de HojaLiquidar: hoja con estado propio que
  /// compone HojaAccion y se abre directa).
  Future<void> _abrirHojaAgregarBono(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          HojaAgregarBono(alGuardar: _agregarBonoDesdeHoja),
    );
  }

  Future<void> _eliminarBono(String id) async {
    // Ronda 17 M4-H1: eliminar bonos es solo del dueño.
    if (!AuthService().isOwner) return;
    // N-7 (1.22): guarda anti-doble toque (no la tenía).
    if (_operando) return;
    // N-6 (1.22): tampoco se eliminan bonos de un mes ya
    // liquidado (misma foto que no se debe reescribir).
    final fila = _bonos.where((b) => '${b['id']}' == id).firstOrNull;
    final entBono = '${fila?['entrenador'] ?? 'ambos'}';
    final objetivosBono =
        entBono == 'ambos' ? const ['duany', 'gabriel'] : [entBono];
    if (objetivosBono.any((c) => _nominaLiquidadaMes[c] == true)) {
      mostrarSnack(context,
          'La nómina de este mes ya está liquidada: no se pueden eliminar bonos',
          significado: SignificadoChip.alerta);
      return;
    }
    _operando = true;
    // Panel Zen pieza 1 (MEDIO): guarda liberada en finally.
    try {
      // 1.39 (Argón M5-13a): una fila RECHAZADA no tiene
      // espejo que borrar: se descarta su op muerta en vez
      // de encolar un eliminar contra un uuid inexistente.
      if (fila?['rechazado'] == true) {
        await BonosNominaService.instance.descartarRechazado(id);
      } else {
        // Fase A 2026-10-25 (A4): encola la eliminación; la
        // lectura fusionada lo oculta al instante.
        await BonosNominaService.instance.eliminar(id);
      }
      final pref = _prefVigente;
      final actualizados =
          await BonosNominaService.instance.leerBonos(pref);
      if (!mounted) return;
      setState(() => _bonos = actualizados);
      if (mounted) {
        mostrarSnack(context, 'Bono eliminado', significado: SignificadoChip.exito);
      }
    } catch (e) {
      // 1.36 H-B3 (136-801): fallo visible, como al agregar.
      AppLog.error('nomina', 'eliminar_bono_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo eliminar el bono: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      _operando = false;
    }
  }

  String _nombreMes(int m) {
    const meses = [
      '',
      'enero',
      'febrero',
      'marzo',
      'abril',
      'mayo',
      'junio',
      'julio',
      'agosto',
      'septiembre',
      'octubre',
      'noviembre',
      'diciembre'
    ];
    return (m >= 1 && m <= 12) ? meses[m] : '';
  }

  /// Claves de entrenador que esta sesión ve en la
  /// nómina: el dueño, las dos; el entrenador, solo la
  /// suya ('mi' como respaldo si su username no es de un
  /// entrenador conocido). (Ajuste Argón, revisión Paso 1:
  /// antes la vista 'mi' sumaba los bonos de ambos y
  /// duplicaba los bonos marcados 'ambos'.)
  List<String> _clavesEntrenadoresNomina() {
    if (AuthService().isOwner) return const ['duany', 'gabriel'];
    // 1.39 (Argón M5-07): la clave sale de la llave ÚNICA
    // (NominaCalc.claveEntrenador: contains en minúsculas),
    // probada contra el username y, si no resuelve, contra
    // el nombre visible. La comparación literal anterior
    // ('duany'/'gabriel' exactos) dejaba a un entrenador con
    // username con apellido en la vista genérica 'mi', sin
    // sus bonos ni comisiones propios.
    final clave =
        NominaCalc.claveEntrenador(AuthService().username) ??
            NominaCalc.claveEntrenador(AuthService().displayName);
    return [clave ?? 'mi'];
  }

  /// (1.30 D4 · UI130-12) Tarjeta breve de resumen de la
  /// nómina: pagados × tarifa en filas de libro, total
  /// base, el aviso de proyección con su texto intacto y
  /// el sello del pre-cálculo. Ninguna cifra se calcula
  /// aquí que no viviera ya en la pantalla (la base es
  /// la de build: clientes pagados × tarifa).
  Widget _tarjetaResumenNomina(
      BuildContext context, double base, String proyeccion) {
    final esDueno = AuthService().isOwner;
    // Ronda 17 M4-H1 (decisión Jc 2026-10-28): sin
    // can_ver_cifras no se muestran las cifras globales;
    // el entrenador ve solo su propia tarjeta.
    final verCifras =
        esDueno || PermisosEntrenador().canVerCifras;
    return Tarjeta(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconoModuloBadge.naranja(Icons.payments_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  esDueno
                      ? 'Nómina por entrenador'
                      : 'Mi nómina',
                  style: AppTexto.titulo,
                ),
              ),
            ],
          ),
          if (verCifras) ...[
            const SizedBox(height: 8),
            FilaLibro(
              concepto: 'Clientes pagados en $_mesEtiqueta',
              monto: '$_clientesPagados',
            ),
            FilaLibro(
              concepto: 'Tarifa por cliente',
              monto: '${fmtMonto(_tarifa)} CUP',
            ),
            const Divider(height: 16),
            FilaLibro(
              concepto: 'Total base',
              monto: '${fmtMonto(base)} CUP',
              // 1.30 (Oleada D6, UI130-32): el total del
              // resumen cuenta hasta su cifra (mismo
              // formato final que el texto).
              valorAnimado: base,
              formatoAnimado: (v) => '${fmtMonto(v)} CUP',
              estiloConcepto: AppTexto.subtitulo,
              estiloMonto: AppTexto.tituloPagina,
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.sm),
            decoration: BoxDecoration(
              color: AppColores.naranja.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.info_rounded,
                    size: 16, color: AppColores.info),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '$proyeccion — no es la cifra final. '
                    'El pago se hace el último día del mes.',
                    style: AppTexto.etiqueta.copyWith(
                      color: AppColores.textoSecundario(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // v1.4.0: sello del pre-cálculo automático.
          Text(
            'Actualizado: $_actualizadoEtiqueta',
            style: AppTexto.etiqueta.copyWith(
              color: AppColores.textoSecundario(context),
            ),
          ),
          // DES-NE-07 (aprobada por Jc 2026-11-21): en la
          // embebida, «Foto del cierre» vive en esta tarjeta
          // (en la suelta sigue en su AppBar).
          if (widget.embebida && esDueno) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _mostrarFotoCierre(),
                icon: const Icon(Icons.image_rounded, size: 18),
                label: const Text('Foto del cierre'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// El desglose de UN entrenador: cifras vivas o las
  /// de su foto de liquidación, y su neto. Lo consumen
  /// la tarjeta del entrenador y la banda del neto
  /// total (ADJ-SISG-01): UNA sola fórmula
  /// (NominaCalc.totalVivo) para las dos superficies.
  /// 1.32 (H-DIN-1, cerrojo (b) del Corte A): si el mes
  /// está liquidado y su foto trae importes, mandan las
  /// cifras CONGELADAS con las que se pagó, no el
  /// cálculo vivo; foto sin importes (fila legada con
  /// NULLs) → cálculo vivo, como manda N-5.
  ({
    double base,
    double bono,
    double comision,
    int dosis,
    double adelantos,
    double deuda,
    double total,
    ({
      double? base,
      double? tarifa,
      double bonos,
      double comisiones,
      double adelantos,
      double deudaEntrante,
      double? neto,
    })? foto,
  }) _desgloseEntrenador(String ent, double base) {
    // 'mi' solo como respaldo si el username no es de un
    // entrenador conocido: en ese caso únicamente los
    // bonos generales ('ambos'), contados UNA sola vez.
    final bono = ent == 'mi' ? _bonoSoloAmbos() : _bonoPara(ent);
    // v1.8.0: la comisión por dosis se suma a la nómina
    // del mes; los adelantos y la deuda arrastrada
    // DESCUENTAN (el exceso queda como deuda, nunca un
    // neto negativo: lo fija totalVivo).
    final comision = _comisionDosis[ent] ?? (dosis: 0, total: 0.0);
    final libro = _libroMes[ent];
    final liquidada = _nominaLiquidadaMes[ent] ?? false;
    final imp = liquidada
        ? AdelantosService.importesDeFotoLiquidacion(
            _fotosLiquidadas[ent])
        : null;
    final baseF = imp?.base ?? base;
    final bonoF = imp?.bonos ?? bono;
    final comisionF = imp?.comisiones ?? comision.total;
    final adelantosF = imp?.adelantos ?? (libro?.adelantos ?? 0);
    final deudaF = imp?.deudaEntrante ?? (libro?.deudaEntrante ?? 0);
    // 1.14 (M5.1): la fórmula vive en NominaCalc.totalVivo.
    final total = imp?.neto ??
        NominaCalc.totalVivo(
          base: baseF,
          bono: bonoF,
          comision: comisionF,
          adelantos: adelantosF,
          deudaEntrante: deudaF,
        );
    return (
      base: baseF,
      bono: bonoF,
      comision: comisionF,
      dosis: comision.dosis,
      adelantos: adelantosF,
      deuda: deudaF,
      total: total,
      foto: imp,
    );
  }

  /// 1.40 (ADJ-SISG-01): la banda grafito protagonista
  /// de Nómina — el NETO TOTAL del mes (la suma de los
  /// netos por entrenador, por la misma fórmula de sus
  /// tarjetas) en display naranja tabular. Es cifra
  /// global: solo se monta con permiso de cifras.
  Widget _bandaNetoNomina(BuildContext context, double base) {
    var total = 0.0;
    for (final ent in _clavesEntrenadoresNomina()) {
      total += _desgloseEntrenador(ent, base).total;
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppEspacio.lg),
      decoration: BoxDecoration(
        color: AppColores.grafitoTactico,
        borderRadius: BorderRadius.circular(AppRadio.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('NETO TOTAL DEL MES',
              style: AppTexto.cabeceraPanel
                  .copyWith(color: AppColores.textoSobreOscuroSuave)),
          const SizedBox(height: AppEspacio.xs),
          Text('${fmtMonto(total)} CUP',
              style: AppTexto.display
                  .copyWith(color: AppColores.naranja)),
        ],
      ),
    );
  }

  /// (1.30 D4 · UI130-12) Una tarjeta por entrenador:
  /// base, bonos, comisión, adelantos y deuda en filas
  /// de libro (FilaLibro), el neto protagonista con su
  /// barra de composición (1.25 T25) y, si la persona
  /// tiene libro de adelantos, su sección incrustada
  /// sin cambios (lista, deuda saliente, acuse y
  /// liquidación viven ahí). Las cifras salen de las
  /// mismas fuentes y de la misma fórmula de siempre
  /// (NominaCalc.totalVivo): solo cambia la pintura.
  Widget _tarjetaEntrenadorNomina(
      BuildContext context, String ent, double base) {
    final nombre = ent == 'duany'
        ? 'Duany'
        : ent == 'gabriel'
            ? 'Gabriel'
            : 'Pago por entrenador';
    // Las cifras salen del desglose compartido (la
    // misma fórmula alimenta la banda del neto total).
    final d = _desgloseEntrenador(ent, base);
    final liquidada = _nominaLiquidadaMes[ent] ?? false;
    final imp = d.foto;
    final baseF = d.base;
    final bonoF = d.bono;
    final comisionF = d.comision;
    final adelantosF = d.adelantos;
    final deudaF = d.deuda;
    final total = d.total;
    final comision = (dosis: d.dosis, total: d.comision);
    // El detalle de la base: de la foto (conteo derivado de
    // su base ÷ su tarifa) o el vivo de siempre.
    final tarifaImp = imp?.tarifa;
    final baseImp = imp?.base;
    final String? detalleBase = imp == null
        ? '$_clientesPagados clientes × '
            '${fmtMonto(_tarifa)} CUP'
        : (tarifaImp != null && tarifaImp > 0 && baseImp != null
            ? '${(baseImp / tarifaImp).round()} clientes × '
                '${fmtMonto(tarifaImp)} CUP'
            : null);
    // Ronda 17 M4-H1: el detalle de la base (conteo ×
    // tarifa) es cifra global: solo con permiso de
    // cifras, como la línea del resumen.
    final verCifras = AuthService().isOwner ||
        PermisosEntrenador().canVerCifras;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.lg),
      child: Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child:
                      Text(nombre, style: AppTexto.subtitulo),
                ),
                if (liquidada)
                  // 1.39 (G-A-26): si la liquidación solo
                  // consta por la op en cola de este
                  // teléfono, el chip lo dice: marcada, a la
                  // espera de sincronizar — no pagada ya en
                  // el servidor.
                  ChipEstado.semantico(
                    texto: (_nominaPendienteSyncMes[ent] ?? false)
                        ? 'Marcada como pagada · se sincronizará'
                        : '✓ nómina pagada',
                    significado: (_nominaPendienteSyncMes[ent] ?? false)
                        ? SignificadoChip.alerta
                        : SignificadoChip.exito,
                  ),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            FilaLibro(
              concepto: 'Base',
              detalle: verCifras ? detalleBase : null,
              monto: '${fmtMonto(baseF)} CUP',
            ),
            if (bonoF != 0)
              FilaLibro(
                concepto: 'Bonos',
                monto:
                    '${bonoF > 0 ? '+' : ''}${fmtMonto(bonoF)} CUP',
                colorMonto: colorCifraNomina(bonoF),
              ),
            if (comisionF != 0)
              FilaLibro(
                concepto: 'Comisión dosis',
                detalle:
                    imp != null ? null : '${comision.dosis} dosis',
                monto: '${comisionF > 0 ? '+' : ''}'
                    '${fmtMonto(comisionF)} CUP',
                colorMonto: colorCifraNomina(comisionF),
              ),
            if (adelantosF != 0)
              // 1.39 (Argón M5-08): adelantos NEGATIVO es una
              // DEVOLUCIÓN (suma), no un descuento: la fila lo
              // nombra y lo pinta a favor; con el «−» fijo se
              // leía «−−500» y en rojo.
              FilaLibro(
                concepto: adelantosF < 0
                    ? 'Devolución de adelanto'
                    : 'Adelantos del mes',
                monto: adelantosF < 0
                    ? '+${fmtMonto(-adelantosF)} CUP'
                    : '−${fmtMonto(adelantosF)} CUP',
                colorMonto: adelantosF < 0
                    ? AppColores.exito
                    : AppColores.error,
              ),
            if (deudaF > 0)
              FilaLibro(
                concepto: 'Deuda anterior',
                monto: '−${fmtMonto(deudaF)} CUP',
                colorMonto: AppColores.error,
              ),
            const Divider(height: 16),
            FilaLibro(
              // 1.39 (G-A-24): una nómina ya liquidada no es
              // «a pagar»: el concepto dice lo que la cifra
              // ES (la misma tarjeta pinta arriba el chip
              // «✓ nómina pagada»).
              concepto: liquidada ? 'NETO PAGADO' : 'NETO A PAGAR',
              monto: '${fmtMonto(total)} CUP',
              // SL-5 G07-11: el NETO se asienta contando
              // hasta su cifra (MontoAnimado vía FilaLibro,
              // el mismo mecanismo del «Total base»).
              valorAnimado: total,
              formatoAnimado: (v) => '${fmtMonto(v)} CUP',
              estiloConcepto: AppTexto.subtitulo,
              // 1.40 (ADJ-SISG-01): el neto por
              // entrenador es bloque destacado en el rol
              // metrica (antes tituloPagina), con el
              // color de cifra de nómina de siempre.
              estiloMonto: AppTexto.metrica
                  .copyWith(color: colorCifraNomina(total)),
            ),
            const SizedBox(height: AppEspacio.sm),
            // 1.25 T25: bajo las cifras, la barra de
            // composición (la misma de Mi Nómina): el
            // «por qué» del neto de un vistazo, no solo
            // cuatro numeritos.
            BarraComposicionNomina(
              bruto: baseF + bonoF + comisionF,
              neto: total,
              descuentos: adelantosF + deudaF,
            ),
            // 1.36 CAMPO C-2: la foto SOLO de este
            // entrenador, para enviársela en particular
            // sin enseñar el neto del otro (privacidad).
            // Solo el dueño comparte fotos del cierre.
            if (AuthService().isOwner &&
                _personasAdelantos.containsKey(ent)) ...[
              const SizedBox(height: AppEspacio.md),
              Align(
                alignment: Alignment.centerLeft,
                child: BotonSecundario(
                  texto: 'Compartir su foto',
                  icono: Icons.share_rounded,
                  onPressed: () => _mostrarFotoCierre(solo: ent),
                ),
              ),
            ],
            if (_personasAdelantos.containsKey(ent))
              _seccionAdelantos(context, ent),
          ],
        ),
      ),
    );
  }

  /// Nombre legible del destino del bono.
  String _nombreDestino(String d) {
    if (d == 'duany') return 'Duany';
    if (d == 'gabriel') return 'Gabriel';
    return 'Ambos';
  }

  /// Fila de bono con nota y botón eliminar.
  /// 1.40 (ADJ-SISG-02): el resumen con cifra del
  /// plegable de bonos — conteo y suma de los bonos que
  /// SÍ cuentan (los rechazados no suman, como en los
  /// totales de NominaCalc); en cero, la fórmula común.
  String _resumenBonos() {
    // Corrección ronda 3 (Neon, gestion-tipo-sis): el
    // CONTEO también es solo de los que cuentan — antes
    // n = _bonos.length incluía los rechazados y un mes
    // con un único bono rechazado rezaba «1 bono · +0
    // CUP». Si ninguno cuenta, la fórmula común del cero.
    final queCuentan = [
      for (final b in _bonos)
        if (b['rechazado'] != true) b,
    ];
    if (queCuentan.isEmpty) return 'Sin movimientos este mes';
    var total = 0.0;
    for (final b in queCuentan) {
      total += (b['monto'] as num?)?.toDouble() ?? 0;
    }
    final n = queCuentan.length;
    return '$n ${n == 1 ? 'bono' : 'bonos'} · '
        '${total == 0 ? '' : (total > 0 ? '+' : '−')}'
        '${fmtMonto(total.abs())} CUP';
  }

  Widget _buildFilaBono(
      BuildContext context, Map<String, dynamic> b) {
    final monto = (b['monto'] as num?)?.toDouble() ?? 0;
    final nota = '${b['nota'] ?? ''}';
    final destino = _nombreDestino('${b['entrenador'] ?? 'ambos'}');
    // 1.28 (M3-A4): un bono rechazado por el servidor se sigue
    // MOSTRANDO (no se pierde en silencio) con su aviso, y no
    // suma en ningún total (NominaCalc lo salta).
    final rechazado = b['rechazado'] == true;
    // 1.36 H-B3 (136-801): con el mes de su destino ya
    // liquidado, el bono no se puede eliminar — el botón
    // nace deshabilitado y el motivo va en el tooltip (no
    // se descubre al tocar).
    final claveDestino = '${b['entrenador'] ?? 'ambos'}';
    final objetivosDestino = claveDestino == 'ambos'
        ? const ['duany', 'gabriel']
        : [claveDestino];
    final destinoLiquidado =
        objetivosDestino.any((c) => _nominaLiquidadaMes[c] == true);
    return Padding(padding: const EdgeInsets.only(bottom: AppEspacio.sm), child: Tarjeta(padding: EdgeInsets.zero, child: ListTile(
        leading: Icon(
          monto >= 0 ? Icons.add_circle_rounded : Icons.remove_circle_rounded,
          color: colorCifraNomina(monto),
        ),
        title: Text(
          '${monto > 0 ? '+' : ''}${fmtMonto(monto)} CUP — $destino',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: (nota.isEmpty && !rechazado)
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (nota.isNotEmpty) Text(nota),
                  if (rechazado)
                    Text(
                      'Rechazado por el servidor: no cuenta en la nómina.',
                      style: AppTexto.metadato
                          .copyWith(color: AppColores.error),
                    ),
                ],
              ),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline_rounded, color: AppColores.error),
          tooltip: destinoLiquidado
              ? 'Mes liquidado: no se puede eliminar'
              : 'Eliminar bono',
          onPressed: destinoLiquidado
              ? null
              : () => _eliminarBono('${b['id']}'),
        ),
      )));
  }

  Future<void> _guardarTarifa() async {
    // Ronda 17 M4-H1: cambiar la tarifa es solo del dueño.
    if (!AuthService().isOwner) return;
    if (_operando) return;
    _operando = true;
    if (mounted) setState(() => _guardandoTarifa = true);
    final texto = _tarifaCtrl.text.trim().replaceAll(',', '.');
    // (1.36 H-A2 136-796 · GD-028) null ≠ valor válido: un
    // campo vacío o no numérico es ERROR VISIBLE y no guarda
    // nada — antes caía a 150 en silencio y el dueño creía
    // haber fijado la tarifa que escribió.
    final tarifa = NominaCalc.montoTolerante(texto);
    if (tarifa == null) {
      _operando = false;
      if (mounted) setState(() => _guardandoTarifa = false);
      mostrarSnack(context,
          'Escribe la tarifa por cliente (un importe válido) antes de guardar.',
          significado: SignificadoChip.error);
      return;
    }
    if (tarifa <= 0) {
      _operando = false;
      if (mounted) setState(() => _guardandoTarifa = false);
      mostrarSnack(context, 'Ingresa una tarifa válida', significado: SignificadoChip.alerta);
      return;
    }
    // Autoauditoría 1.22 #1: la guarda se libera en finally,
    // como en los cinco métodos que corrigió el panel en la
    // pieza 1 (este quedó fuera): si setPagoEntrenador lanzaba
    // (BD/prefs), _operando quedaba pegado y TODAS las acciones
    // de dinero de la pantalla morían hasta recrearla.
    try {
      await PerfilService.instance.setPagoEntrenador(tarifa.toInt());
      // SL-5 BG-03: tras el await real, la pantalla pudo
      // desmontarse: sin esta guarda el setState de abajo
      // lanzaba «setState() called after dispose()» (la
      // guarda vecina solo protegía el snack).
      if (!mounted) return;
      // Argón Acceso #9: que el cambio viaje ya, no en el próximo
      // evento de sync.
      SyncEngine.instance.push();
      // 1.39 (Argón M5-12): el estado y el campo conservan
      // el ENTERO guardado (setPagoEntrenador ya guardó
      // toInt()): con 150.5 escrito, la pantalla seguía
      // calculando con 150.5 mientras el servidor y el
      // próximo arranque usaban 150.
      setState(() {
        _tarifa = tarifa.toInt().toDouble();
        _tarifaCtrl.text = '${tarifa.toInt()}';
      });
      if (mounted) {
        mostrarSnack(context, 'Tarifa actualizada', significado: SignificadoChip.exito);
      }
    } finally {
      _operando = false;
      if (mounted) setState(() => _guardandoTarifa = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 1.39 (Argón M5-07): el candado de can_view_payroll
    // vive TAMBIÉN aquí, como en MiNominaScreen — la
    // pantalla es alcanzable por un entrenador desde el
    // Home («Mi base del mes») y enseñaba la nómina
    // completa de ambos sin tener el permiso.
    if (!AuthService().isOwner &&
        !PermisosEntrenador().canViewPayroll) {
      return Scaffold(
        appBar: widget.embebida
            ? null
            : appBarIron(context, 'Nómina del mes'),
        body: const Center(
            child: Text('No tienes permiso para ver la nómina.')),
      );
    }
    // v1.3.9: el entrenador también puede ver su nómina.
    // El dueño ve el desglose completo + bonos por entrenador.
    final pagoPorCliente = _tarifa;
    final base = _clientesPagados * pagoPorCliente;
    final ahora = ahoraHabana();
    final proyeccion =
        'Proyección al día ${ahora.day.toString().padLeft(2, '0')}/'
        '${ahora.month.toString().padLeft(2, '0')}';
    final esDueno = AuthService().isOwner;
    return Scaffold(
      appBar: widget.embebida
          ? null
          : appBarIron(
        context,
        'Nómina del mes',
        acciones: [
          // 1.28 (M3-C3): la foto del cierre como imagen con
          // marca, lista para compartir (solo dueño).
          if (esDueno && !_cargando)
            IconButton(
              icon: const Icon(Icons.image_rounded),
              tooltip: 'Foto del cierre',
              onPressed: _mostrarFotoCierre,
            ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            // SL-5 G07-3: nombre por hecho real — baja los
            // cambios del alcance de pagos si están viejos y
            // relee la nómina (no un «Actualizar» genérico).
            tooltip: 'Bajar cambios',
            onPressed: _actualizarNomina,
          ),
        ],
      ),
      body: _cargando
          // 1.28 (M3-C6): esqueleto espejo de la pantalla.
          ? const SkeletonNomina()
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudo cargar la nómina',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
              : RefrescoIron(
              onRefresh: _actualizarNomina,
              child: ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                // 1.36 H-B3 (136-804): embebida no hay
                // AppBar — las acciones vivían en el cuerpo.
                // DES-NE-07 (aprobada por Jc 2026-11-21): la
                // fila permanente de dos botones SALE —
                // «Bajar cambios» queda como icono junto al
                // título de la pestaña y «Foto del cierre»
                // pasa a la tarjeta de resumen.
                if (widget.embebida) ...[
                  Align(
                    alignment: Alignment.centerRight,
                    child: IconButton(
                      icon: const Icon(Icons.refresh_rounded),
                      tooltip: 'Bajar cambios',
                      onPressed: _actualizarNomina,
                    ),
                  ),
                ],
                // 1.23 (W2): la puerta del cierre de mes guiado
                // vive aquí (solo dueño): es la pantalla desde
                // la que naturalmente se cierra el mes.
                if (esDueno) ...[
                  Tarjeta(
                    onTap: () async {
                      // (136-776) guarda síncrona: un doble
                      // toque no apila dos Cierre de mes.
                      if (_operando) return;
                      _operando = true;
                      try {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const CierreMesScreen()),
                        );
                      } finally {
                        _operando = false;
                      }
                      if (!mounted) return;
                      _cargar();
                    },
                    child: Row(
                      children: [
                        IconoModuloBadge.verde(
                            Icons.event_available_rounded),
                        const SizedBox(width: AppEspacio.md),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Text('Cierre de mes guiado',
                                  style: AppTexto.subtitulo),
                              Text(
                                'La ruta completa: sync, nómina, '
                                'arqueo, entregas y respaldo, paso '
                                'a paso con verificación.',
                                style: AppTexto.secundario,
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppEspacio.lg),
                ],
                // 1.40 (ADJ-SISG-01): la banda grafito
                // del neto total abre la pantalla (solo
                // con permiso de cifras, como el resumen).
                // Corrección ronda 3 (Neon, gestion-tipo-sis):
                // la banda suma SOLO sobre las claves
                // visibles; para un entrenador con cifras la
                // única clave es la suya y la banda duplicaba
                // su propia tarjeta con rótulo de total
                // global. La banda «total» solo existe si
                // suma a más de uno (sin fuga: nunca sumó al
                // otro entrenador).
                if ((esDueno ||
                        PermisosEntrenador().canVerCifras) &&
                    _clavesEntrenadoresNomina().length > 1) ...[
                  _bandaNetoNomina(context, base),
                  const SizedBox(height: 16),
                ],
                // (1.30 D4 · UI130-12) la megatarjeta se
                // parte en tres piezas: resumen breve,
                // una tarjeta por entrenador y las
                // tarjetas de bonos y tarifa.
                _tarjetaResumenNomina(context, base, proyeccion),
                const SizedBox(height: 16),
                for (final ent in _clavesEntrenadoresNomina())
                  _tarjetaEntrenadorNomina(context, ent, base),
                // v1.3.9: bonos por entrenador (solo dueño)
                // 1.40 (ADJ-SISG-02): el desglose de bonos
                // nace PLEGADO (ExpansionTile del tema) con
                // su resumen con cifra en el subtítulo.
                if (esDueno) ...[
                  Tarjeta(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: EdgeInsets.zero,
                      title: const Text(
                        'Bonos del mes',
                        style: AppTexto.titulo,
                      ),
                      subtitle: Text(_resumenBonos(),
                          style: AppTexto.secundario),
                      children: [
                        const SizedBox(height: 8),
                        if (_bonos.isEmpty)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Sin bonos este mes.',
                              style: AppTexto.cuerpo.copyWith(
                                color: AppColores
                                    .textoSecundario(context),
                              ),
                            ),
                          ),
                        for (final b in _bonos)
                          _buildFilaBono(context, b),
                        // 1.36 H-B3 (136-801): con el mes
                        // liquidado, la tarjeta lo EXPLICA y
                        // «Agregar bono» nace deshabilitado
                        // si ya no queda destino editable.
                        if (_nominaLiquidadaMes.values
                            .any((v) => v == true)) ...[
                          const SizedBox(height: 8),
                          Text(
                            'La nómina de este mes ya está '
                            'liquidada'
                            '${_nominaLiquidadaMes['duany'] == true && _nominaLiquidadaMes['gabriel'] == true ? '' : ' para ${_nominaLiquidadaMes['duany'] == true ? 'Duany' : 'Gabriel'}'}'
                            ': sus bonos no se pueden cambiar.',
                            style: AppTexto.secundario,
                          ),
                        ],
                        const Divider(height: 24),
                        // (1.30 D4 · UI130-12) el formulario
                        // en línea sale de la tarjeta:
                        // agregar un bono es una hoja.
                        BotonPrimario(
                          texto: 'Agregar bono',
                          icono: Icons.add_rounded,
                          onPressed: (_nominaLiquidadaMes['duany'] ==
                                      true &&
                                  _nominaLiquidadaMes['gabriel'] ==
                                      true)
                              ? null
                              : () => _abrirHojaAgregarBono(context),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Tarifa por cliente (movido desde Administración)
                  // 1.40 (ADJ-SISG-02): también nace
                  // plegada, con la tarifa vigente en el
                  // subtítulo.
                  Tarjeta(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: EdgeInsets.zero,
                      title: const Text(
                        'Tarifa por cliente',
                        style: AppTexto.titulo,
                      ),
                      subtitle: Text(
                          '${fmtMonto(_tarifa)} CUP por cada '
                          'cliente que pagó',
                          style: AppTexto.secundario),
                      children: [
                        const SizedBox(height: 8),
                        // UI136-08: Wrap en vez de Row — a
                        // 1,45× etiqueta + campo + botón no
                        // caben en una línea y la fila
                        // desbordaba; ahora el campo y el
                        // botón bajan bajo la etiqueta.
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment:
                              WrapCrossAlignment.center,
                          children: [
                            const Text(
                              'CUP por cada cliente que pagó:',
                              style: AppTexto.cuerpo,
                            ),
                            SizedBox(
                              width: 150,
                              // (1.30 D4 · UI130-12) la
                              // tarifa gasta CampoMoneda
                              // del kit (D3): sufijo CUP
                              // dentro del campo y el
                              // mismo texto limpio que
                              // _guardarTarifa ya parsea.
                              child: CampoMoneda(
                                controller: _tarifaCtrl,
                              ),
                            ),
                            BotonPrimario(
                              texto: 'Guardar',
                              cargando: _guardandoTarifa,
                              onPressed: _guardandoTarifa
                                  ? null
                                  : _guardarTarifa,
                              expandido: false,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
              ),
            ),
    );
  }

  // ----------------------------------------------------------------
  // v1.8.0: Adelantos — sección por entrenador (lista del mes,
  // registrar/anular solo dueño, marcar nómina como pagada).
  // ----------------------------------------------------------------

  /// T22 (1.20): línea de acuse de la nómina liquidada: si
  /// el entrenador ya confirmó (espejo), su fecha; si no,
  /// que sigue pendiente de su confirmación.
  Widget _lineaAcuseNomina(
      BuildContext context, String ent, String nombre) {
    final conf = _confirmacionMes[ent];
    final fechaConf = '${conf?['confirmada_en'] ?? ''}';
    if (conf != null && fechaConf.length >= 10) {
      return Padding(
        padding: const EdgeInsets.only(top: AppEspacio.xs),
        child: Text(
          '✓ $nombre confirmó que recibió su nómina el '
          '${fmtFecha(fechaConf.substring(0, 10))}.',
          style:
              AppTexto.cuerpo.copyWith(color: AppColores.exito),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.xs),
      child: Text(
        'Nómina liquidada · $nombre aún no confirma la '
        'recepción.',
        style: AppTexto.secundario,
      ),
    );
  }

  Widget _seccionAdelantos(BuildContext context, String ent) {
    final persona = _personasAdelantos[ent]!;
    final libro = _libroMes[ent];
    // 1.39 (Argón M5-12): el mes cargado, no el del reloj.
    final pref = _prefVigente;
    final items = (libro?.items ?? const [])
        .where((e) => '${e['mes_nomina']}' == pref)
        .toList();
    final todos = _eventosAdelantos[ent] ?? const [];
    final anulados = <int>{
      for (final e in todos)
        if (e['reverso_de'] != null)
          (e['reverso_de'] as num).toInt(),
    };
    final esDueno = AuthService().isOwner;
    final liquidada = _nominaLiquidadaMes[ent] ?? false;
    // 1.40 (ADJ-SISG-02): la sección de adelantos nace
    // PLEGADA dentro de la tarjeta del entrenador, con
    // su resumen con cifra en el subtítulo (la suma con
    // signo del mes: adelanto resta, devolución suma).
    final adelantosMes = libro?.adelantos ?? 0;
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            leading: Icon(Icons.payments_rounded,
                size: 18, color: AppColores.textoSecundario(context)),
            title: Text('Adelantos de ${persona.nombre}',
                style: AppTexto.subtitulo),
            subtitle: Text(
              items.isEmpty
                  ? 'Sin movimientos este mes'
                  : '${items.length} '
                      '${items.length == 1 ? 'movimiento' : 'movimientos'} · '
                      // Corrección ronda 3 (Neon, gestion-tipo-sis):
                      // con movimientos que se compensan (adelanto
                      // anulado o devuelto) la suma neta es 0 y el
                      // signo salía «−0 CUP»: el cero va sin signo.
                      '${adelantosMes == 0 ? '' : (adelantosMes > 0 ? '−' : '+')}'
                      '${fmtMonto(adelantosMes.abs())} CUP',
              style: AppTexto.secundario,
            ),
            children: [
              if (esDueno && !liquidada)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Registrar'),
                    onPressed: () =>
                        _dialogoRegistrarAdelanto(context, ent),
                  ),
                ),
              if (items.isEmpty)
                // Corrección ronda 3 (Neon, gestion-tipo-sis):
                // el vacío ya NO repite el botón de registrar:
                // el «Registrar» de la cabecera del pliegue
                // (arriba, misma acción) es la única salida —
                // había DOS botones seguidos para lo mismo y
                // la fila (texto + botón sin Flexible)
                // desbordaba en ancho estrecho a 1,45×.
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Sin adelantos este mes.',
                      style: AppTexto.cuerpo),
                )
              else
                for (final e in items)
                  _filaAdelanto(context, e, anulados, esDueno,
                      liquidada: liquidada,
                      entrenadorId: persona.id,
                      mesNomina: pref),
          if (libro != null && libro.deudaSaliente > 0)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.xs),
              child: Text(
                'Queda una deuda de ${fmtMonto(libro.deudaSaliente)} '
                'CUP para el mes que viene.',
                style: AppTexto.metadato.copyWith(color: AppColores.error),
              ),
            ),
          // T22 (1.20): acuse del entrenador (solo lectura
          // para el dueño; el entrenador confirma en su
          // pantalla «Mi nómina»).
          if (liquidada) _lineaAcuseNomina(context, ent, persona.nombre),
          if (esDueno && !liquidada)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.fact_check_rounded, size: 18),
                label: const Text('Marcar nómina del mes como pagada'),
                onPressed: () async {
                  // N-7 (1.22): guarda anti-doble toque en la
                  // liquidación (un doble toque encolaba dos
                  // liquidaciones del mismo mes).
                  if (_operando) return;
                  _operando = true;
                  try {
                    // T22 (1.20): el resumen se calcula ANTES
                    // del diálogo: lo que el dueño ve al
                    // confirmar es exactamente la foto que
                    // viaja con la liquidación.
                    final libroLiq = _libroMes[ent];
                    final baseLiq = _clientesPagados * _tarifa;
                    final bonoLiq = ent == 'mi'
                        ? _bonoSoloAmbos()
                        : _bonoPara(ent);
                    final comisionLiq =
                        _comisionDosis[ent]?.total ?? 0;
                    final adelantosLiq = libroLiq?.adelantos ?? 0;
                    final deudaLiq = libroLiq?.deudaEntrante ?? 0;
                    final netoLiq = NominaCalc.totalVivo(
                      base: baseLiq,
                      bono: bonoLiq,
                      comision: comisionLiq,
                      adelantos: adelantosLiq,
                      deudaEntrante: deudaLiq,
                    );
                    // 1.29 (Oleada 2, FB-14): aviso honesto
                    // ANTES de confirmar el pago — si en
                    // ESTE teléfono quedan ventas de
                    // servicio de esta persona aún en cola,
                    // su comisión no está en el neto de la
                    // foto (la foto del dueño es del
                    // espejo): liquidar sin decirlo pagaba
                    // de menos en silencio. El conteo es el
                    // de la foto espejo+cola (atribuidas a
                    // ella, sin las ya espejadas).
                    var ventasSinSubir = 0;
                    final tidPersona = persona.telegramId;
                    if (tidPersona != null) {
                      try {
                        final espejoVentas = await LocalDb.instance
                            .allMirror('servicio_ventas');
                        ventasSinSubir = servicios_lib
                            .ventasEnColaDeEntrenador(
                          ops: await servicios_lib
                              .opsPendientesServicios(),
                          uuidsEspejo: {
                            for (final v in espejoVentas)
                              '${v['op_uuid'] ?? ''}',
                          },
                          telegramId: tidPersona,
                          tidSesion: AuthService().telegramId,
                        );
                      } catch (_) {}
                    }
                    if (!context.mounted) return;
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('¿Nómina pagada?'),
                        content: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Resumen de ${persona.nombre}:',
                                style: AppTexto.subtitulo),
                            const SizedBox(height: AppEspacio.sm),
                            Text('Clientes que pagaron: '
                                '$_clientesPagados × '
                                '${fmtMonto(_tarifa)} CUP'),
                            Text('Base: ${fmtMonto(baseLiq)} CUP'),
                            if (bonoLiq > 0)
                              Text('Bono: ${fmtMonto(bonoLiq)} CUP'),
                            if (comisionLiq > 0)
                              Text('Comisión por dosis: '
                                  '${fmtMonto(comisionLiq)} CUP'),
                            if (adelantosLiq > 0)
                              Text('Adelantos: '
                                  '−${fmtMonto(adelantosLiq)} CUP'),
                            if (deudaLiq > 0)
                              Text('Deuda del mes anterior: '
                                  '−${fmtMonto(deudaLiq)} CUP'),
                            const Divider(),
                            Text('Neto a pagar: '
                                '${fmtMonto(netoLiq)} CUP',
                                style: AppTexto.subtitulo),
                            const SizedBox(height: AppEspacio.sm),
                            const Text(
                                'Se marca la nómina de este mes '
                                'como PAGADA. Desde ese momento, '
                                'los adelantos que se registren '
                                'con fecha de este mes caerán en '
                                'la nómina del mes siguiente (el '
                                'mes pagado no se reescribe). El '
                                'entrenador verá este resumen y '
                                'podrá confirmar que la recibió.'),
                            // 1.29 (FB-14): el aviso de ventas
                            // sin subir, DENTRO del diálogo y
                            // antes del «Sí, pagada».
                            if (ventasSinSubir > 0) ...[
                              const SizedBox(height: AppEspacio.sm),
                              Text(
                                'Ojo: en ESTE teléfono quedan '
                                '$ventasSinSubir '
                                'venta${ventasSinSubir == 1 ? '' : 's'} '
                                'de ${persona.nombre} sin subir. '
                                'Su comisión entrará cuando se '
                                'sincronicen; el neto de arriba '
                                'aún no la trae.',
                                style: AppTexto.secundario.copyWith(
                                    color: AppColores.alertaTexto(ctx),
                                    fontWeight: FontWeight.w600),
                              ),
                            ],
                          ],
                        ),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                Navigator.of(ctx).pop(false),
                            child: const Text('Cancelar'),
                          ),
                          FilledButton(
                            onPressed: () =>
                                Navigator.of(ctx).pop(true),
                            child: const Text('Sí, pagada'),
                          ),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    // 1.28 (M3-A4): lo que se LIQUIDA se
                    // recalcula FRESCO tras el «Sí, pagada». El
                    // diálogo mostró la foto de pantalla (es lo
                    // que el dueño leyó), pero entre la carga
                    // de la pantalla y la confirmación pudo
                    // entrar un sync, un adelanto o un bono: la
                    // liquidación congelaba entonces una foto
                    // VIEJA como si fuera la del momento de
                    // pagar. Se rearma desde la foto compartida
                    // (con su guardia de huella) + el conteo
                    // asegurado del precálculo + los bonos por
                    // el camino con migración. Si la persona ya
                    // no está en la foto fresca, no se liquida
                    // nada y se avisa: jamás liquidar a ciegas.
                    // 1.39 (Argón M5-02): si la foto fresca no
                    // se puede armar (fallo de lectura
                    // señalado por fotoNominaMes), no se
                    // liquida a ciegas: el mismo aviso que
                    // cuando la persona ya no está en la foto.
                    final FotoNominaMes fotoF;
                    try {
                      fotoF = await fotoNominaMes(pref);
                    } catch (e) {
                      AppLog.error('nomina',
                          'liquidar_foto_fallo',
                          d: '$e');
                      if (mounted) {
                        mostrarSnack(context,
                            'No se pudo recalcular la nómina '
                            'de ${persona.nombre}: inténtalo de nuevo',
                            significado: SignificadoChip.error);
                      }
                      return;
                    }
                    final personaF = fotoF.personas[ent];
                    final libroF = fotoF.libroMes[ent];
                    if (personaF == null) {
                      if (mounted) {
                        mostrarSnack(context,
                            'No se pudo recalcular la nómina '
                            'de ${persona.nombre}: inténtalo de nuevo',
                            significado: SignificadoChip.error);
                      }
                      return;
                    }
                    final pagaronF =
                        await NominaPrecalc.instance.asegurar(pref);
                    final bonosF =
                        await leerBonosMesConMigracion(pref);
                    final bonoF = ent == 'mi'
                        ? NominaCalc.bonoSoloAmbos(bonosF)
                        : NominaCalc.bonosPara(bonosF, ent);
                    final comisionF =
                        fotoF.comisionDosis[ent]?.total ?? 0;
                    final baseF =
                        pagaronF * fotoF.tarifa.toDouble();
                    final adelantosF = libroF?.adelantos ?? 0;
                    final deudaF = libroF?.deudaEntrante ?? 0;
                    final netoF = NominaCalc.totalVivo(
                      base: baseF,
                      bono: bonoF,
                      comision: comisionF,
                      adelantos: adelantosF,
                      deudaEntrante: deudaF,
                    );
                    // 1.39 (G-A-25): si la foto fresca difiere
                    // de la cifra que el dueño confirmó, el
                    // consentimiento fue sobre OTRA cifra: se
                    // re-muestra el diálogo con la fresca y se
                    // exige una segunda confirmación antes de
                    // liquidar. Si coincide, se liquida directo.
                    if (fotoNominaDifiereDeConfirmada(
                      baseConfirmada: baseLiq,
                      bonoConfirmado: bonoLiq,
                      comisionConfirmada: comisionLiq,
                      adelantosConfirmados: adelantosLiq,
                      deudaConfirmada: deudaLiq,
                      netoConfirmado: netoLiq,
                      pagaronConfirmados: _clientesPagados,
                      baseFresca: baseF,
                      bonoFresco: bonoF,
                      comisionFresca: comisionF,
                      adelantosFrescos: adelantosF,
                      deudaFresca: deudaF,
                      netoFresco: netoF,
                      pagaronFrescos: pagaronF,
                    )) {
                      if (!context.mounted) return;
                      final ok2 = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('La cifra cambió'),
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Text(
                                  'Al recalcular, la nómina de '
                                  '${personaF.nombre} ya no es la '
                                  'que confirmaste '
                                  '(${fmtMonto(netoLiq)} CUP):',
                                  style: AppTexto.subtitulo),
                              const SizedBox(height: AppEspacio.sm),
                              Text('Clientes que pagaron: '
                                  '$pagaronF × '
                                  '${fmtMonto(fotoF.tarifa.toDouble())} CUP'),
                              Text('Base: ${fmtMonto(baseF)} CUP'),
                              if (bonoF > 0)
                                Text('Bono: ${fmtMonto(bonoF)} CUP'),
                              if (comisionF > 0)
                                Text('Comisión por dosis: '
                                    '${fmtMonto(comisionF)} CUP'),
                              if (adelantosF > 0)
                                Text('Adelantos: '
                                    '−${fmtMonto(adelantosF)} CUP'),
                              if (deudaF > 0)
                                Text('Deuda del mes anterior: '
                                    '−${fmtMonto(deudaF)} CUP'),
                              const Divider(),
                              Text('Neto a pagar: '
                                  '${fmtMonto(netoF)} CUP',
                                  style: AppTexto.subtitulo),
                              const SizedBox(height: AppEspacio.sm),
                              const Text(
                                  '¿Liquidar con esta cifra nueva?'),
                            ],
                          ),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(ctx).pop(false),
                              child: const Text('Cancelar'),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.of(ctx).pop(true),
                              child: const Text('Sí, liquidar'),
                            ),
                          ],
                        ),
                      );
                      if (ok2 != true) return;
                    }
                    await AdelantosService.instance.liquidarNomina(
                      mes: pref,
                      entrenadorId: personaF.id,
                      entrenadorNombre: personaF.nombre,
                      entrenadorTelegramId: personaF.telegramId,
                      tarifaPorCliente: fotoF.tarifa.toDouble(),
                      neto: netoF,
                      base: baseF,
                      bonos: bonoF,
                      comisiones: comisionF,
                      adelantos: adelantosF,
                      deudaEntrante: deudaF,
                    );
                    // 1.39 (G-A-26): liquidarNomina solo
                    // ENCOLA la op (el push va en segundo
                    // plano, sin await): el respaldo real de
                    // la liquidación en este instante es «en
                    // cola», y el diálogo de abajo se rotula
                    // con ese estado, no como hecho del
                    // servidor.
                    final estadoLiq = await AdelantosService
                        .instance
                        .estadoLiquidacionNomina(pref, personaF.id);
                    final liqPendienteSync = estadoLiq ==
                        EstadoLiquidacionNomina.pendienteSync;
                    if (mounted) {
                      // 1.28 (M3-B1): el resumen LISTO PARA
                      // ENVIAR, armado con las cifras FRESCAS
                      // que se acaban de liquidar (las mismas
                      // que entraron en liquidarNomina): el
                      // dueño lo comparte al entrenador sin
                      // reescribir ni una cifra. La deuda
                      // saliente se deriva de esas mismas
                      // cifras (el exceso de adelantos + deuda
                      // sobre el bruto, la semántica del libro).
                      final brutoF = baseF + bonoF + comisionF;
                      final deudaSalienteF =
                          (adelantosF + deudaF) > brutoF
                              ? (adelantosF + deudaF) - brutoF
                              : 0.0;
                      final textoResumen = textoResumenNominaWhatsApp(
                        nombre: personaF.nombre,
                        mesEtiqueta:
                            '${_nombreMes(int.parse(pref.substring(5, 7)))} '
                            'de ${pref.substring(0, 4)}',
                        clientesPagados: pagaronF,
                        tarifa: fotoF.tarifa.toDouble(),
                        base: baseF,
                        bono: bonoF,
                        comision: comisionF,
                        adelantos: adelantosF,
                        deudaEntrante: deudaF,
                        deudaSaliente: deudaSalienteF,
                        neto: netoF,
                      );
                      await showDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          // 1.39 (G-A-26): con la op aún en
                          // cola, el título dice el estado
                          // local real; «Nómina pagada ✓»
                          // solo si ya consta aplicada o
                          // espejada al abrir el diálogo.
                          title: Text(liqPendienteSync
                              ? 'Marcada como pagada · se sincronizará'
                              : 'Nómina pagada ✓'),
                          content: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (liqPendienteSync) ...[
                                  const Text(
                                      'La liquidación quedó marcada '
                                      'en este teléfono: se '
                                      'sincronizará en cuanto haya '
                                      'conexión y aún no consta '
                                      'aplicada en el servidor.'),
                                  const SizedBox(
                                      height: AppEspacio.sm),
                                ],
                                SelectableText(textoResumen),
                              ],
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(ctx).pop(),
                              child: const Text('Cerrar'),
                            ),
                            FilledButton.icon(
                              icon: const Icon(Icons.share_rounded,
                                  size: 18),
                              label: const Text('Compartir resumen'),
                              onPressed: () =>
                                  Share.share(textoResumen),
                            ),
                          ],
                        ),
                      );
                      if (mounted) _cargar();
                    }
                  } finally {
                    _operando = false;
                  }
                },
              ),
            ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filaAdelanto(BuildContext context, Map<String, dynamic> e,
      Set<int> anulados, bool esDueno,
      {bool liquidada = false,
      String? entrenadorId,
      String? mesNomina}) {
    final id = (e['id'] as num?)?.toInt();
    final esReverso = e['reverso_de'] != null;
    final estaAnulado = id != null && anulados.contains(id);
    final pendiente = e['pendiente'] == 1;
    final anulacionPendiente = e['anulacion_pendiente'] == 1;
    final correccionPendiente =
        e['origen_corregido_pendiente'] == 1;
    final monto = (e['monto'] as num?)?.toDouble() ?? 0;
    final origen = '${e['origen'] ?? ''}' == 'fondo_dueno'
        ? 'del bolsillo de Jc'
        : 'de la caja del turno';
    final metodo = '${e['metodo'] ?? 'efectivo'}';
    final nota = '${e['nota'] ?? ''}';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1.36 H-B3 (136-772): la fecha ya no va en una
          // caja fija de 86 dp — con texto grande a 360 dp
          // la fila desbordaba; la fecha cede con elipsis y
          // el importe también.
          Flexible(
            flex: 0,
            child: Text('${e['fecha'] ?? ''}',
                style: AppTexto.metadato,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  esReverso
                      ? 'Anulación de adelanto'
                      : 'Adelanto ($metodo, $origen)',
                  style: AppTexto.secundario.copyWith(
                    decoration: estaAnulado
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                if (nota.isNotEmpty)
                  Text(nota,
                      style: AppTexto.metadato),
                if (estaAnulado)
                  Text('anulado',
                      style: AppTexto.metadato.copyWith(color: AppColores.error)),
                if (anulacionPendiente)
                  const Text('anulación en curso…',
                      style: AppTexto.metadato),
                if (correccionPendiente)
                  const Text('corrección de origen en curso…',
                      style: AppTexto.metadato),
                if (pendiente)
                  const Text('pendiente de sincronizar',
                      style: AppTexto.metadato),
              ],
            ),
          ),
          Flexible(
            flex: 0,
            child: Text(
              '${monto >= 0 ? '' : '+'}${fmtMonto(monto.abs())} CUP',
              style: AppTexto.secundario.copyWith(color: esReverso ? AppColores.exito : AppColores.error, fontWeight: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
            ),
          ),
          if (esDueno &&
              !liquidada &&
              !esReverso &&
              !estaAnulado &&
              !anulacionPendiente &&
              id != null)
            IconButton(
              icon: const Icon(Icons.undo_rounded, size: 18),
              tooltip: 'Anular adelanto',
              onPressed: () async {
                // N-7 (1.22): guarda anti-doble toque.
                if (_operando) return;
                _operando = true;
                try {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('¿Anular este adelanto?'),
                      content: const Text(
                          'Se crea el apunte contrario (nunca se '
                          'borra). Si la caja de ese día ya se '
                          'liquidó, la anulación queda marcada como '
                          'fuera de cierre y no toca arqueos '
                          'cerrados.'),
                      actions: [
                        TextButton(
                          onPressed: () =>
                              Navigator.of(ctx).pop(false),
                          child: const Text('Cancelar'),
                        ),
                        FilledButton(
                          onPressed: () =>
                              Navigator.of(ctx).pop(true),
                          child: const Text('Anular'),
                        ),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  try {
                    await AdelantosService.instance.anular(id,
                        entrenadorId: entrenadorId,
                        mesNomina: mesNomina);
                  } catch (err) {
                    // M1: mes liquidado (u otro rechazo): se avisa
                    // y no se recarga como si hubiera funcionado.
                    if (mounted) {
                      AppLog.error('nomina', 'anular_adelanto_fallo', d: '$err');
                      mostrarSnack(context, mensajeErrorAmable(err), significado: SignificadoChip.error);
                    }
                    return;
                  }
                  if (mounted) _cargar();
                } finally {
                  _operando = false;
                }
              },
            ),
          // W3 (1.20): corregir el origen (solo dueño, mes sin
          // liquidar; mismas guardas que anular). Sin sentido
          // si ya es fondo_dueno por transferencia: no hay a
          // dónde moverlo.
          if (esDueno &&
              !liquidada &&
              !esReverso &&
              !estaAnulado &&
              !anulacionPendiente &&
              !correccionPendiente &&
              id != null &&
              ('${e['origen'] ?? 'caja_turno'}' == 'caja_turno' ||
                  metodo == 'efectivo'))
            IconButton(
              icon: const Icon(Icons.swap_horiz_rounded, size: 18),
              tooltip: 'Corregir origen',
              onPressed: () => _dialogoCorregirOrigen(context, e,
                  entrenadorId: entrenadorId, mesNomina: mesNomina),
            ),
        ],
      ),
    );
  }

  /// W3 (1.20): diálogo de corrección de origen de un adelanto.
  /// Explica el efecto en simple por dirección; la op la
  /// valida el servidor (guarda de mes liquidado incluida).
  ///
  /// Autoauditoría 1.22 #1 (2026-11-03): era la única acción
  /// de dinero de la pantalla sin la guarda _operando de N-7:
  /// un doble toque abría dos diálogos y podía encolar dos
  /// correcciones del mismo adelanto. La guarda vive en este
  /// envoltorio; el cuerpo no cambia.
  Future<void> _dialogoCorregirOrigen(
      BuildContext context, Map<String, dynamic> e,
      {String? entrenadorId, String? mesNomina}) async {
    if (_operando) return;
    _operando = true;
    try {
      await _dialogoCorregirOrigenReal(context, e,
          entrenadorId: entrenadorId, mesNomina: mesNomina);
    } finally {
      _operando = false;
    }
  }

  Future<void> _dialogoCorregirOrigenReal(
      BuildContext context, Map<String, dynamic> e,
      {String? entrenadorId, String? mesNomina}) async {
    final id = (e['id'] as num?)?.toInt();
    if (id == null) return;
    final origenActual = '${e['origen'] ?? 'caja_turno'}';
    final metodo = '${e['metodo'] ?? 'efectivo'}';
    var destino =
        origenActual == 'caja_turno' ? 'fondo_dueno' : 'caja_turno';
    // (M2-A A4) UNA sola foto de personas para todo el flujo:
    // _personasAdelantos puede recargarse con el diálogo
    // abierto y leer nombre/gaveta de dos fotos distintas
    // mezclaba el payload.
    final fotoPersonas = _personasAdelantos;
    // Gaveta inicial: la actual si se reconoce; si no, la del
    // propio adelanto.
    final gavetaActual = LocalDb.normalizarTelegramId(e['descuenta_a']);
    var gaveta = entrenadorId ?? 'duany';
    for (final entry in fotoPersonas.entries) {
      if (entry.value.telegramId != null &&
          entry.value.telegramId == gavetaActual) {
        gaveta = entry.key;
        break;
      }
    }
    // 1.36 H-C2 (136-797): la gaveta inicial ES la
    // opción que el selector va a mostrar — si la
    // reconocida no está entre las personas de la foto,
    // manda la primera (antes el selector pintaba una y
    // el guardado resolvía otra: fotoPersonas[gaveta]
    // podía ser null y descuentaA salía vacío).
    if (!fotoPersonas.containsKey(gaveta) &&
        fotoPersonas.isNotEmpty) {
      gaveta = fotoPersonas.keys.first;
    }
    final nombreEntrenador =
        fotoPersonas[entrenadorId]?.nombre ?? 'el entrenador';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Corregir origen del adelanto'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                origenActual == 'caja_turno'
                    ? 'Hoy este adelanto cuenta como que salió de '
                        'la caja del turno (está en el «pendiente '
                        'a entregar» de un entrenador).'
                    : 'Hoy este adelanto cuenta como que salió de '
                        'tu bolsillo (no está en el «pendiente a '
                        'entregar» de nadie).',
                style: AppTexto.secundario,
              ),
              const SizedBox(height: 12),
              Text('¿De dónde salió en realidad?',
                  style: AppTexto.metadato.copyWith(fontWeight: FontWeight.w700)),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Mi bolsillo'),
                    selected: destino == 'fondo_dueno',
                    onSelected: (_) =>
                        setLocal(() => destino = 'fondo_dueno'),
                  ),
                  if (metodo == 'efectivo')
                    ChoiceChip(
                      label: const Text('Caja del turno'),
                      selected: destino == 'caja_turno',
                      onSelected: (_) =>
                          setLocal(() => destino = 'caja_turno'),
                    ),
                ],
              ),
              if (destino == 'caja_turno') ...[
                const SizedBox(height: 8),
                const Text('Sale de la gaveta de:',
                    style: AppTexto.metadato),
                SelectorIron<String>(
                  valor: fotoPersonas.containsKey(gaveta)
                      ? gaveta
                      : (fotoPersonas.keys.isNotEmpty
                          ? fotoPersonas.keys.first
                          : gaveta),
                  tituloPanel: 'Sale de la gaveta de',
                  opciones: [
                    for (final entry in fotoPersonas.entries)
                      OpcionSelector(entry.key, entry.value.nombre),
                  ],
                  alCambiar: (v) =>
                      setLocal(() => gaveta = v ?? gaveta),
                ),
                Text(
                  'Pasará a contar en el «pendiente a entregar» '
                  'de ese entrenador y seguirá descontando de la '
                  'nómina de $nombreEntrenador.',
                  style: AppTexto.metadato,
                ),
              ] else
                Text(
                  'Dejará de contar como pendiente a entregar de '
                  'cualquier entrenador. Seguirá descontando de '
                  'la nómina de $nombreEntrenador.',
                  style: AppTexto.metadato,
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Corregir'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await AdelantosService.instance.corregirOrigen(id,
          nuevoOrigen: destino,
          descuentaA: destino == 'caja_turno'
              ? fotoPersonas[gaveta]?.telegramId
              : null,
          entrenadorId: entrenadorId,
          mesNomina: mesNomina);
    } catch (err) {
      if (mounted) {
        AppLog.error('nomina', 'mover_adelanto_fallo', d: '$err');
        mostrarSnack(context, mensajeErrorAmable(err),
            significado: SignificadoChip.error);
      }
      return;
    }
    if (mounted) {
      mostrarSnack(context,
          'Origen corregido (se sincronizará)',
          significado: SignificadoChip.exito);
      _cargar();
    }
  }

  Future<void> _dialogoRegistrarAdelanto(
      BuildContext context, String ent) async {
    // Ronda 17 M4-H1: registrar adelantos es solo del dueño.
    if (!AuthService().isOwner) return;
    // N-7 (1.22): guarda anti-doble toque.
    if (_operando) return;
    _operando = true;
    try {
      // (M2-A A4) UNA sola foto de personas: persona y
      // gavetaPersona salen de la MISMA lectura (antes la
      // gaveta se re-leía tras el diálogo y una recarga
      // intermedia mezclaba dos fotos en el payload).
      final fotoPersonas = _personasAdelantos;
      final persona = fotoPersonas[ent]!;
      // 1.27: sin identificador sincronizado ni se abre
      // el diálogo — la op nacería con entrenador='' y
      // el servidor la rechazaría tras anunciar
      // «registrado» en falso (caso del puente
      // 2026-10-26). El servicio trae la misma guarda
      // como última palabra (registrar()).
      if (persona.id.trim().isEmpty) {
        mostrarSnack(context,
            'Aún no se sincronizó el identificador de '
            '${persona.nombre}: sincroniza y vuelve a '
            'intentarlo.',
            significado: SignificadoChip.alerta);
        return;
      }
      // 1.25 T118 (F2-23): el diálogo es un StatefulWidget
      // propio con DialogoApp (antes AlertDialog +
      // StatefulBuilder en línea); posee y dispone sus
      // controladores y devuelve los datos en un record. Las
      // gavetas salen de las personas conocidas de la foto
      // (antes 'duany'/'gabriel' escritos a mano: tercer
      // sitio de la misma lista, F2-14).
      final gavetas = <({String username, String nombre})>[
        for (final e in fotoPersonas.entries)
          (username: e.key, nombre: e.value.nombre),
      ];
      if (!gavetas.any((g) => g.username == ent)) {
        gavetas.add((username: ent, nombre: persona.nombre));
      }
      // 1.32 (Fase 3 — Momento 3B): el neto vivo del
      // mes en curso de ESTE entrenador, con la misma
      // fórmula de la foto del cierre (totalVivo contra
      // G-40): base del mes + su bono + su comisión −
      // sus adelantos ya dados − su deuda entrante. Es
      // el techo blando del aviso del diálogo.
      final libroEnt = _libroMes[ent];
      final nominaAcumuladaEnt = NominaCalc.totalVivo(
        base: _clientesPagados * _tarifa,
        bono: _bonoPara(ent),
        comision: _comisionDosis[ent]?.total ?? 0,
        adelantos: libroEnt?.adelantos ?? 0,
        deudaEntrante: libroEnt?.deudaEntrante ?? 0,
      );
      final datos = await showDialog<
          ({
            int monto,
            DateTime fecha,
            String nota,
            String metodo,
            String origen,
            String gaveta
          })>(
        context: context,
        builder: (ctx) => _DialogoRegistrarAdelanto(
          nombreEntrenador: persona.nombre,
          gavetaInicial: ent,
          gavetas: gavetas,
          nominaAcumulada: nominaAcumuladaEnt,
        ),
      );
      if (datos == null) return;
      final gavetaPersona = fotoPersonas[datos.gaveta];
      // 1.27: si el servicio corta el registro (sin id o
      // sin gaveta para el efectivo de caja), se muestra
      // SU motivo y jamás el «registrado» de éxito.
      try {
        await AdelantosService.instance.registrar(
          entrenadorId: persona.id,
          entrenadorNombre: persona.nombre,
          entrenadorTelegramId: persona.telegramId,
          monto: datos.monto,
          fecha: datos.fecha,
          nota: datos.nota,
          metodo: datos.metodo,
          origen: datos.origen,
          descuentaA: gavetaPersona?.telegramId,
        );
      } catch (err) {
        if (mounted) {
          mostrarSnack(
              context,
              mensajeErrorAmable(err),
              significado: SignificadoChip.error);
        }
        return;
      }
      if (mounted) {
        mostrarSnack(context, 'Adelanto registrado (se sincronizará)', significado: SignificadoChip.exito);
        _cargar();
      }
    } finally {
      _operando = false;
    }
  }
}

/// 1.32 (Oleada 2, Fase 1 — desviación 3): la tarjeta
/// TarjetaNominaEntrenador (v1.3.9, para la Home vieja
/// del entrenador) se retiró: cero llamadores en lib/ y
/// test/ (grep probado al retirarla). El resumen del
/// entrenador vive en MiNominaScreen, su destino de
/// siempre, y en la pestaña «Mi Nómina» del Pilar 4.

/// 1.32 (Oleada 2, Fase 3 — Momento 3B del plano, G-42):
/// el aviso EN VIVO del diálogo de adelantos cuando el
/// monto supera la nómina acumulada del mes: «Este
/// adelanto supera la nómina acumulada de [Nombre] en
/// X CUP; el excedente pasará como deuda arrastrada al
/// próximo mes». [nominaAcumulada] es el neto vivo del
/// mes en curso (NominaCalc.totalVivo con los
/// adelantos ya dados y la deuda entrante: lo que aún
/// puede adelantarse sin arrastrar). Solo aplica con
/// la fecha dentro del mes en curso — las cifras son
/// de este mes; con otra fecha el aviso se apaga en
/// vez de comparar contra el mes equivocado. El
/// aviso NO bloquea: arrastrar deuda es un resultado
/// legítimo y diseñado; solo se advierte antes de
/// guardar. null = sin aviso.
/// 1.39 (G-A-25): ¿la foto FRESCA de la nómina difiere de
/// la que el dueño confirmó en el diálogo de liquidación?
/// Compara el neto Y cada componente (base, bono,
/// comisión, adelantos, deuda entrante y el conteo de
/// clientes que pagaron): si algo cambió entre la carga
/// de pantalla y el «Sí, pagada», el consentimiento fue
/// sobre otra cifra y hay que reconfirmar con la fresca.
/// Tolerancia de centavo por componente. PURA.
bool fotoNominaDifiereDeConfirmada({
  required double baseConfirmada,
  required double bonoConfirmado,
  required double comisionConfirmada,
  required double adelantosConfirmados,
  required double deudaConfirmada,
  required double netoConfirmado,
  required int pagaronConfirmados,
  required double baseFresca,
  required double bonoFresco,
  required double comisionFresca,
  required double adelantosFrescos,
  required double deudaFresca,
  required double netoFresco,
  required int pagaronFrescos,
}) {
  bool distinto(double a, double b) => (a - b).abs() > 0.01;
  return distinto(baseConfirmada, baseFresca) ||
      distinto(bonoConfirmado, bonoFresco) ||
      distinto(comisionConfirmada, comisionFresca) ||
      distinto(adelantosConfirmados, adelantosFrescos) ||
      distinto(deudaConfirmada, deudaFresca) ||
      distinto(netoConfirmado, netoFresco) ||
      pagaronConfirmados != pagaronFrescos;
}

String? avisoAdelantoQueExcedeNomina({
  required String nombreEntrenador,
  required int monto,
  required double nominaAcumulada,
  required bool enMesActual,
}) {
  if (!enMesActual || monto <= nominaAcumulada) return null;
  return 'Este adelanto supera la nómina acumulada de '
      '$nombreEntrenador en ${fmtMonto(monto - nominaAcumulada)} '
      'CUP; el excedente pasará como deuda arrastrada al '
      'próximo mes';
}

/// 1.25 T118 (F2-23): diálogo «Registrar adelanto» como
/// StatefulWidget propio con DialogoApp: posee y dispone sus
/// controladores, la validación del monto va inline (B6) y la
/// fecha se muestra con fmtFecha. Devuelve los datos en un
/// record o null si se cancela.
class _DialogoRegistrarAdelanto extends StatefulWidget {
  final String nombreEntrenador;
  final String gavetaInicial;
  final List<({String username, String nombre})> gavetas;

  /// 1.32 (Fase 3 — Momento 3B): el neto vivo del mes
  /// en curso del entrenador (contra G-40), para el
  /// aviso en vivo de exceso.
  final double nominaAcumulada;

  const _DialogoRegistrarAdelanto({
    required this.nombreEntrenador,
    required this.gavetaInicial,
    required this.gavetas,
    required this.nominaAcumulada,
  });

  @override
  State<_DialogoRegistrarAdelanto> createState() =>
      _DialogoRegistrarAdelantoState();
}

class _DialogoRegistrarAdelantoState
    extends State<_DialogoRegistrarAdelanto> {
  final _montoCtrl = TextEditingController();
  final _notaCtrl = TextEditingController();
  late DateTime _fecha = ahoraHabana();
  String _metodo = 'efectivo';
  String _origen = 'caja_turno';
  late String _gaveta = widget.gavetaInicial;
  String? _errorMonto;

  @override
  void dispose() {
    _montoCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.32 (Fase 3 — Momento 3B): el aviso de exceso se
    // calcula en CADA repintado (el pad y el selector
    // de fecha hacen setState al cambiar): es el
    // «calcula en vivo» del plano.
    final hoyAviso = ahoraHabana();
    final avisoExceso = avisoAdelantoQueExcedeNomina(
      nombreEntrenador: widget.nombreEntrenador,
      monto: int.tryParse(_montoCtrl.text.trim()) ?? 0,
      nominaAcumulada: widget.nominaAcumulada,
      enMesActual: _fecha.year == hoyAviso.year &&
          _fecha.month == hoyAviso.month,
    );
    return DialogoApp(
      titulo: 'Adelanto a ${widget.nombreEntrenador}',
      iconoTitulo: Icons.payments_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1.32 (O2F2, Pieza 4): el adelanto se teclea con
            // el pad en modo ENTERO («pesos enteros» de
            // siempre); la validación de Registrar queda
            // donde estaba.
            CampoMontoPad(
              etiqueta: 'Monto (CUP entero)',
              valor: _montoCtrl.text,
              sufijo: 'CUP',
              onTap: () async {
                final v = await mostrarHojaMontoPad(
                  context,
                  titulo: 'Monto del adelanto (CUP)',
                  valorInicial: _montoCtrl.text,
                  sufijo: 'CUP',
                  decimales: false,
                );
                if (v == null || !mounted) return;
                _montoCtrl.text = v;
                setState(() => _errorMonto = null);
              },
            ),
            if (_errorMonto != null) ...[
              const SizedBox(height: 8),
              ErrorInline(_errorMonto!),
            ],
            if (avisoExceso != null) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 18, color: AppColores.alerta),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      avisoExceso,
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Fecha: '),
                TextButton(
                  onPressed: () async {
                    final f = await showDatePicker(
                      context: context,
                      initialDate: _fecha,
                      firstDate: DateTime(_fecha.year - 1, 1, 1),
                      lastDate: ahoraHabana(),
                    );
                    if (f != null) {
                      setState(() => _fecha = f);
                    }
                  },
                  child: Text(fmtFecha(_fecha.toIso8601String())),
                ),
              ],
            ),
            Text('Método',
                style: AppTexto.metadato.copyWith(fontWeight: FontWeight.w700)),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Efectivo'),
                  selected: _metodo == 'efectivo',
                  onSelected: (_) =>
                      setState(() => _metodo = 'efectivo'),
                ),
                ChoiceChip(
                  label: const Text('Transferencia'),
                  selected: _metodo == 'transferencia',
                  onSelected: (_) =>
                      setState(() => _metodo = 'transferencia'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('¿De dónde sale?',
                style: AppTexto.metadato.copyWith(fontWeight: FontWeight.w700)),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Caja del turno'),
                  selected: _origen == 'caja_turno',
                  onSelected: (_) =>
                      setState(() => _origen = 'caja_turno'),
                ),
                ChoiceChip(
                  label: const Text('Mi bolsillo'),
                  selected: _origen == 'fondo_dueno',
                  onSelected: (_) =>
                      setState(() => _origen = 'fondo_dueno'),
                ),
              ],
            ),
            if (_origen == 'caja_turno' && _metodo == 'efectivo') ...[
              const SizedBox(height: 8),
              const Text('Sale de la gaveta de:',
                  style: AppTexto.metadato),
              SelectorIron<String>(
                valor: _gaveta,
                tituloPanel: 'Sale de la gaveta de',
                opciones: [
                  for (final g in widget.gavetas)
                    OpcionSelector(g.username, g.nombre),
                ],
                alCambiar: (v) =>
                    setState(() => _gaveta = v ?? widget.gavetaInicial),
              ),
              const Text(
                'Ese dinero ya no estará en su «pendiente a '
                'entregar»: cuadra con su arqueo.',
                style: AppTexto.metadato,
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _notaCtrl,
              maxLength: 80,
              decoration: const InputDecoration(
                  labelText: 'Nota (opcional)'),
            ),
          ],
        ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            final monto = int.tryParse(_montoCtrl.text.trim());
            if (monto == null || monto <= 0) {
              setState(() => _errorMonto =
                  'Monto inválido: entero mayor que 0');
              return;
            }
            Navigator.of(context).pop((
              monto: monto,
              fecha: _fecha,
              nota: _notaCtrl.text,
              metodo: _metodo,
              origen: _origen,
              gaveta: _gaveta,
            ));
          },
          child: const Text('Registrar'),
        ),
      ],
    );
  }
}

/// (1.30 D4 · UI130-12) Hoja para agregar un bono de
/// nómina: dueña de sus controladores y de la selección
/// de entrenador (la regla de la casa para hojas con
/// campos), raíz HojaAccion del kit (D3). La validación
/// del monto usa la misma regla y el mismo mensaje que
/// tenía el formulario en línea (montoTolerante: un
/// 'Infinity'/'NaN' pegado no pasa); el guardado lo
/// ejecuta la pantalla vía [alGuardar], que conserva
/// las guardas de dueño, doble toque y mes liquidado.
/// El monto admite negativos (un bono de -500
/// descuenta), por eso el campo es CampoTexto con
/// teclado con signo y no CampoMoneda: el formateador
/// del kit rechaza el signo.
class HojaAgregarBono extends StatefulWidget {
  final Future<bool> Function({
    required String entrenador,
    required double monto,
    required String nota,
  }) alGuardar;

  const HojaAgregarBono({super.key, required this.alGuardar});

  @override
  State<HojaAgregarBono> createState() => _HojaAgregarBonoState();
}

class _HojaAgregarBonoState extends State<HojaAgregarBono> {
  final _montoCtrl = TextEditingController();
  final _notaCtrl = TextEditingController();
  String _entrenador = 'ambos'; // 'duany', 'gabriel', 'ambos'
  bool _guardando = false;

  @override
  void dispose() {
    _montoCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    if (_guardando) return;
    final texto = _montoCtrl.text.trim().replaceAll(',', '.');
    // Autoauditoría 1.22 #1: montoTolerante (N-2) en vez
    // del tryParse crudo, la misma regla del formulario
    // en línea que esta hoja sustituye.
    final monto = NominaCalc.montoTolerante(texto) ?? 0;
    if (monto == 0) {
      mostrarSnack(context, 'Ingresa un monto válido',
          significado: SignificadoChip.alerta);
      return;
    }
    // Captura síncrona de la nota y del destino antes
    // del primer await (Pasada 2 de Argón, 1.20: con la
    // captura tras el await, un doble toque duplicaba).
    final nota = _notaCtrl.text.trim();
    final entrenador = _entrenador;
    setState(() => _guardando = true);
    try {
      final ok = await widget.alGuardar(
          entrenador: entrenador, monto: monto, nota: nota);
      if (ok && mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return HojaAccion(
      titulo: 'Agregar bono',
      icono: Icons.star_rounded,
      cuerpo: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Selector de entrenador (el mismo del
          // formulario en línea).
          SelectorIronForm<String>(
            valorInicial: _entrenador,
            etiqueta: 'Para',
            opciones: const [
              OpcionSelector('ambos', 'Ambos'),
              OpcionSelector('duany', 'Duany'),
              OpcionSelector('gabriel', 'Gabriel'),
            ],
            alCambiar: (v) =>
                setState(() => _entrenador = v ?? 'ambos'),
          ),
          const SizedBox(height: 8),
          CampoTexto(
            controller: _montoCtrl,
            teclado: const TextInputType.numberWithOptions(
                decimal: true, signed: true),
            hint: 'Monto en CUP (Ej: 2000 o -500)',
            icono: Icons.payments_rounded,
          ),
          const SizedBox(height: 8),
          CampoTexto(
            controller: _notaCtrl,
            hint: 'Nota: por qué se otorga...',
            icono: Icons.note_rounded,
            maxLineas: 2,
          ),
        ],
      ),
      pie: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _guardando
                  ? null
                  : () => Navigator.of(context).maybePop(),
              child: const Text('Cancelar'),
            ),
          ),
          const SizedBox(width: AppEspacio.md),
          Expanded(
            child: BotonPrimario(
              texto: 'Guardar bono',
              icono: Icons.add_rounded,
              cargando: _guardando,
              onPressed: _guardando ? null : _guardar,
            ),
          ),
        ],
      ),
    );
  }
}
