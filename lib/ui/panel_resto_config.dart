/// Pantallas H del Panel (1.11.0): H1, H2, H5.
///
/// - H1: ajustes del gym en un sitio. ENLAZA lo que ya tiene pantalla
///   (C6 precios, D6 especiales) y solo edita métodos aceptados y
///   textos base. Los cambios rigen hacia adelante, nunca reescriben
///   pagos pasados (los cobros guardan su monto congelado).
/// - H2: registro mensual, VISOR de solo lectura + «Copiar resumen en
///   Markdown». La app JAMÁS escribe el archivo maestro.
/// - H4 (retirada en 1.25 T38): su pantalla intermedia de un solo
///   enlace sobraba; el hub de Turnos llega directo al editor único.
/// - H5: copia de seguridad, EXPORTAR solo (sin restauración).
///   Antes de copiar: PRAGMA wal_checkpoint(TRUNCATE). NUNCA VACUUM.
///   Solo el .db, sin fotos personales. Aviso fijo de copia en frío
///   con el contador de ops pendientes visible ANTES de exportar.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

import '../auth.dart';
import '../bloque2_resto.dart';
import '../version_app.dart';
import '../copia_seguridad.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../nomina_calc.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'dialogo_pago.dart' show metodosAceptadosEfectivos;
import 'panel_resto_caja.dart';
import 'tarifas_especiales.dart';
import '../app_log.dart';
import '../errores_sync.dart';

void _ir(BuildContext context, Widget pantalla) {
  Navigator.push(context, RutaIron(builder: (_) => pantalla));
}

// ---------------------------------------------------------------------------
// H1
// ---------------------------------------------------------------------------

class AjustesGymScreen extends StatefulWidget {
  const AjustesGymScreen({super.key});
  @override
  State<AjustesGymScreen> createState() => _AjustesGymScreenState();
}

/// 1.25 T106: una fila del editor de textos base
/// (clave + texto), con sus controladores propios.
class _FilaTextoBase {
  final claveCtrl = TextEditingController();
  final textoCtrl = TextEditingController();
  _FilaTextoBase([String clave = '', String texto = '']) {
    claveCtrl.text = clave;
    textoCtrl.text = texto;
  }

  void dispose() {
    claveCtrl.dispose();
    textoCtrl.dispose();
  }
}

class _AjustesGymScreenState extends State<AjustesGymScreen> {
  bool _cargando = true;
  // 1.39 G8-08 (consolidado nº49): la carga falló — la
  // pantalla pinta el error con Reintentar y _guardar se
  // niega: antes los valores por defecto (y los textos
  // vacíos) se pintaban como buenos y se podían ENVIAR,
  // borrando los textos del negocio anunciando éxito.
  bool _errorCarga = false;
  // 1.23 AT-14: candado anti-doble-toque del guardado.
  bool _guardando = false;
  // 1.25 T106: configuración SIN sintaxis — métodos como
  // interruptores y textos base como filas, nada de
  // comas ni JSON en crudo.
  bool _metEfectivo = true;
  bool _metTransferencia = true;
  final List<_FilaTextoBase> _filasTextos = [];

  // 1.26 (auditoría de botones, BAJA): firma de lo cargado
  // para avisar «cambios sin guardar» al salir — T89 lo
  // puso en Horario del Gym e Información pública y aquí
  // faltaba: salir descartaba los cambios en silencio.
  String _firmaCargada = '';

  // La firma se calcula sobre la forma NORMALIZADA (la
  // misma que arma el guardado): una fila vacía, una
  // clave con espacios o una clave repetida no cuentan
  // como cambio, porque guardar no cambiaría nada
  // (autoauditoría 1.26: la firma cruda daba falsos
  // «cambios sin guardar»).
  String get _firmaActual => jsonEncode({
        'e': _metEfectivo,
        't': _metTransferencia,
        'textos': textosBaseDesdeFilas([
          for (final f in _filasTextos)
            (f.claveCtrl.text, f.textoCtrl.text)
        ]),
      });

  bool get _hayCambios =>
      !_cargando &&
      _firmaCargada.isNotEmpty &&
      _firmaActual != _firmaCargada;

  @override
  void dispose() {
    for (final f in _filasTextos) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // 1.39 G8-09 (nº33): guarda de rol antes de cargar —
    // pantalla solo del dueño, sin rama de solo lectura.
    if (AuthService().isOwner) {
      _cargar();
    } else {
      _cargando = false;
    }
  }

  Future<void> _cargar() async {
    // P-GES-89 (A-14): el reintento también pinta «cargando»
    // (antes la pantalla seguía enseñando lo viejo sin señal
    // mientras recargaba).
    if (mounted) setState(() => _cargando = true);
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02;
    // aquí además _hayCambios exige !_cargando, así que
    // una carga muerta se leía como «sin cambios»).
    try {
      await _cargarDatos();
      if (mounted) setState(() => _errorCarga = false);
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // 1.39 G8-08: y se VE (estado de error), no se pinta
      // como si los valores por defecto fueran los reales.
      if (mounted) setState(() => _errorCarga = true);
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  /// P-GES-89 (A-18): cuántos textos base traía la carga —
  /// guardar con CERO textos habiendo textos cargados es un
  /// BORRADO y se confirma nombrándolo.
  int _textosCargadosN = 0;

  Future<void> _cargarDatos() async {
    final aj = await LocalDb.instance.getAjustes();
    // Los métodos salen por la MISMA función que los lee
    // en el diálogo de cobro (efectivo/transferencia).
    final metodos = metodosAceptadosEfectivos(aj['metodos_aceptados']);
    _metEfectivo = metodos.efectivo;
    _metTransferencia = metodos.transferencia;
    // P-GES-89 (A-14): la recarga SUSTITUYE las filas, no las
    // suma: antes cada reintento añadía otra copia de cada
    // texto (con controladores duplicados sin disponer).
    for (final f in _filasTextos) {
      f.dispose();
    }
    _filasTextos.clear();
    final textos = aj['textos_base'];
    _textosCargadosN = 0;
    if (textos is Map) {
      for (final e in textos.entries) {
        _filasTextos
            .add(_FilaTextoBase('${e.key}', '${e.value ?? ''}'));
        _textosCargadosN++;
      }
    }
    _firmaCargada = _firmaActual;
    if (mounted) setState(() => _cargando = false);
  }

  /// A10-12·m: quitar un texto base resuelve la fila por
  /// IDENTIDAD, no por el índice capturado antes del await
  /// de confirmación.
  Future<void> _quitarTextoBase(_FilaTextoBase fila) async {
    // F2E-19: quitar pide confirmación, como la ✕
    // gemela de Incidencias.
    final ok = await DialogoApp.confirmar(
      context,
      titulo: '¿Quitar este texto?',
      mensaje: 'El texto base se '
          'quitará de la lista al '
          'guardar los ajustes.',
      aceptar: 'Quitar',
      peligro: true,
      icono: Icons.delete_outline_rounded,
    );
    if (ok && mounted) {
      setState(() {
        fila.dispose();
        _filasTextos.remove(fila);
      });
    }
  }

  Future<void> _guardar() async {
    // 1.39 G8-08 (nº49): guarda de dueño EN el guardado (el
    // build solo no basta) y negativa si la carga falló: los
    // textos irían vacíos al servidor.
    if (!AuthService().isOwner) return;
    if (_errorCarga) {
      mostrarSnack(context,
          'Los ajustes no se cargaron; no se guardó nada. Reintenta la carga.',
          significado: SignificadoChip.error);
      return;
    }
    // 1.23 AT-14 (auditoría total de Argón): sin candado, un
    // doble toque encolaba la op de configuración dos veces y
    // disparaba dos syncs; el botón además quedaba activo
    // durante la espera. Guarda + botón deshabilitado mientras
    // guarda (patrón _operacionEnCurso del Panel).
    if (_guardando) return;
    setState(() => _guardando = true);
    try {
      // Corrección panel 1.11 (ALTO): el servidor exige lista
      // para metodos_aceptados y mapa para textos_base — las
      // puras de T106 arman exactamente esas formas desde
      // los interruptores y las filas, sin sintaxis.
      final metodos = metodosDesdeInterruptores(
        efectivo: _metEfectivo,
        transferencia: _metTransferencia,
      );
      // Argón lote 4 MEDIO: dejar la lista en [] dejaba la
      // app sin métodos de pago válidos. Se rechaza.
      if (metodos.isEmpty) {
        throw Exception('Debe quedar al menos un método de pago');
      }
      final textos = textosBaseDesdeFilas([
        for (final f in _filasTextos)
          (f.claveCtrl.text, f.textoCtrl.text),
      ]);
      // P-GES-89 (A-18): guardar con cero textos habiendo
      // textos cargados BORRA todos los textos base del gym:
      // se confirma nombrando el borrado y su alcance, nunca
      // sale en silencio como un guardado más.
      if (textos.isEmpty && _textosCargadosN > 0) {
        final confirma = await DialogoApp.confirmar(
          context,
          titulo: 'Borrar todos los textos base',
          mensaje: 'Vas a guardar SIN textos base: se borran '
              'los $_textosCargadosN textos guardados del gym '
              '(textos_base quedará vacío). Esto se sincroniza '
              'a todos los teléfonos.',
          aceptar: 'Borrar y guardar',
          cancelar: 'Cancelar',
          icono: Icons.delete_forever_rounded,
          peligro: true,
        );
        if (!confirma) return;
      }
      await guardarConfigGym({
        'metodos_aceptados': metodos,
        // Argón lote 4 MEDIO: omitir la clave dejaba el valor
        // VIEJO (sin filas = mapa vacío = limpio, como antes).
        'textos_base': textos,
      });
      // 1.26: lo guardado es la nueva firma (salir ya no
      // pregunta: no hay cambios sin guardar).
      _firmaCargada = _firmaActual;
      _textosCargadosN = textos.length;
      if (mounted) {
        mostrarSnack(context, 'Ajustes guardados (se sincronizarán)', significado: SignificadoChip.exito);
      }
    } catch (e) {
      // 1.36 H-B3 (136-820): snack amable; el detalle a la
      // bitácora (antes salía la Exception cruda).
      AppLog.error('ajustes_gym', 'guardar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, mensajeErrorAmable(e),
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Ajustes del gym'),
          body: const Center(
              child: Padding(padding: EdgeInsets.all(AppEspacio.lg), child: Text('Solo el dueño puede ver esta pantalla.', textAlign: TextAlign.center))));
    }
    // 1.26 (BAJA): atrás con cambios sin guardar pregunta,
    // mismo patrón que T89 en Horario del Gym.
    return PopScope(
      canPop: !_hayCambios,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final salir = await DialogoApp.confirmar(
          context,
          titulo: 'Cambios sin guardar',
          mensaje:
              'Tienes cambios en los ajustes del gym que aún no se han guardado.',
          aceptar: 'Salir sin guardar',
          cancelar: 'Seguir editando',
          icono: Icons.warning_amber_rounded,
          peligro: true,
        );
        if (salir && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
      appBar: appBarIron( 'Ajustes del gym'),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando ajustes…')
          : _errorCarga
              // 1.39 G8-08: error con salida, no los valores
              // por defecto pintados como los del negocio.
              ? EstadoError(
                  titulo: 'No se pudieron cargar los ajustes',
                  detalle:
                      'La lectura falló en este teléfono; lo que ves no son los ajustes reales y no se puede guardar. Reinténtalo.',
                  onReintentar: _cargar,
                )
              : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                const Text(
                  // 1.25 T36: antes decía «una sola pantalla de
                  // precios» y no era cierto (Tipos de pago y
                  // Otros precios también editan montos).
                  'Los precios y períodos NO se editan aquí: viven '
                  'en el módulo de Precios del Panel. Esto enlaza '
                  'las mismas pantallas, no duplica.',
                  style: AppTexto.secundario,
                ),
                const SizedBox(height: 12),
                // 1.25 T106: métodos como INTERRUPTORES
                // (los dos únicos que la app reconoce) y
                // textos base como FILAS etiquetadas.
                const Text('Métodos de pago aceptados',
                    style: AppTexto.titulo),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Efectivo'),
                  subtitle: const Text(
                      'El cobro en mano, el de siempre.'),
                  value: _metEfectivo,
                  onChanged: _guardando
                      ? null
                      : (v) => setState(() => _metEfectivo = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Transferencia'),
                  subtitle: const Text(
                      'A la tarjeta del gym (precio de '
                      'transferencia).'),
                  value: _metTransferencia,
                  onChanged: _guardando
                      ? null
                      : (v) =>
                          setState(() => _metTransferencia = v),
                ),
                if (!_metEfectivo && !_metTransferencia)
                  Text(
                    'Debe quedar al menos un método encendido '
                    'para poder guardar.',
                    // P-GES-95: rol *Texto resuelto por tema,
                    // no el color de relleno crudo.
                    style: AppTexto.cuerpo.copyWith(
                        color: AppColores.errorTexto(context)),
                  ),
                const SizedBox(height: 12),
                const Text('Textos base', style: AppTexto.titulo),
                const Text(
                  'Textos reutilizables del gym, por nombre. '
                  'Ejemplo: nombre «saludo», texto «Hola, te '
                  'escribimos de Iron Body Gym». Sin filas, no '
                  'hay textos.',
                  style: AppTexto.secundario,
                ),
                const SizedBox(height: 8),
                // P-GES-89 (B-03): cada texto base se edita
                // como TARJETA propia y legible: cabecera con
                // su nombre (o «Texto sin nombre») y quitar a
                // la derecha; debajo, nombre y texto a lo ancho.
                for (final fila in _filasTextos)
                  _TarjetaTextoBase(
                    fila: fila,
                    onQuitar: () => _quitarTextoBase(fila),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Añadir texto'),
                    onPressed: () => setState(
                        () => _filasTextos.add(_FilaTextoBase())),
                  ),
                ),
                const SizedBox(height: 12),
                // F2E-19: los enlaces de navegación van tras
                // los controles editables, agrupados como
                // «Ir a…» declarado — no mandan sobre ellos.
                const Text('Ir a…', style: AppTexto.titulo),
                const SizedBox(height: 8),
                Tarjeta(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.tune_rounded,
                        color: AppColores.textoSecundario(context)),
                    title: const Text('Precios por método',
                        style: AppTexto.cuerpo),
                    trailing:
                        const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => _ir(context, const PreciosMetodoScreen()),
                  ),
                ),
                Tarjeta(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.local_offer_rounded,
                        color: AppColores.textoSecundario(context)),
                    title: const Text('Tarifas especiales',
                        style: AppTexto.cuerpo),
                    trailing:
                        const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => _ir(context, const TarifasScreen()),
                  ),
                ),
                                const SizedBox(height: 12),
                // La vista previa: así queda lo que se va
                // a guardar, en lenguaje común.
                Tarjeta(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Vista previa',
                          style: AppTexto.titulo),
                      const SizedBox(height: 4),
                      Text(
                        'Al cobrar se ofrecerá: '
                        '${[
                          if (_metEfectivo) 'Efectivo',
                          if (_metTransferencia) 'Transferencia',
                        ].join(' y ')}'
                        '${!_metEfectivo && !_metTransferencia ? '— (ninguno)' : ''}',
                        style: AppTexto.cuerpo,
                      ),
                      for (final f in _filasTextos)
                        if (f.claveCtrl.text.trim().isNotEmpty &&
                            f.textoCtrl.text.trim().isNotEmpty)
                          Text(
                            'Texto «${f.claveCtrl.text.trim()}»: '
                            '${f.textoCtrl.text}',
                            style: AppTexto.cuerpo,
                          ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 1.36 H-B3 (136-820): con CERO métodos
                // activos, Guardar nace deshabilitado y el
                // motivo va debajo — no se descubre en el
                // snack de error al tocar.
                BotonPrimario(
                  texto: 'Guardar y sincronizar',
                  onPressed: (_guardando ||
                          (!_metEfectivo && !_metTransferencia))
                      ? null
                      : _guardar,
                  cargando: _guardando,
                  expandido: false,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Los cambios rigen hacia adelante: ningún cobro ya '
                  'hecho cambia su monto.',
                  style: AppTexto.secundario,
                ),
              ],
            ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// H2
// ---------------------------------------------------------------------------

/// A10-12·m: la tarjeta de UN texto base (cabecera con su
/// nombre, quitar y los dos campos), fuera del build de
/// Ajustes. La fila viaja por identidad.
class _TarjetaTextoBase extends StatefulWidget {
  final _FilaTextoBase fila;
  final VoidCallback onQuitar;
  const _TarjetaTextoBase(
      {required this.fila, required this.onQuitar});

  @override
  State<_TarjetaTextoBase> createState() => _TarjetaTextoBaseState();
}

class _TarjetaTextoBaseState extends State<_TarjetaTextoBase> {
  @override
  Widget build(BuildContext context) {
    final fila = widget.fila;
    final nombre = fila.claveCtrl.text.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    nombre.isEmpty
                        ? 'Texto sin nombre'
                        : 'Texto «$nombre»',
                    style: AppTexto.subtitulo,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Quitar este texto',
                  onPressed: widget.onQuitar,
                ),
              ],
            ),
            CampoTexto(
              controller: fila.claveCtrl,
              etiqueta: 'Nombre',
              hint: 'saludo',
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppEspacio.sm),
            CampoTexto(
              controller: fila.textoCtrl,
              etiqueta: 'Texto',
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
    );
  }
}

class RegistroMensualScreen extends StatefulWidget {
  const RegistroMensualScreen({super.key});
  @override
  State<RegistroMensualScreen> createState() =>
      _RegistroMensualScreenState();
}

class _RegistroMensualScreenState extends State<RegistroMensualScreen> {
  bool _cargando = true;
  // (136-802) triestado de carga con EstadoError y reintento.
  String? _errorCarga;
  ResumenIngresos? _resumen;
  int _pagaron = 0;
  String _mes = '';

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // Argón lote 4 MEDIO: el visor muestra todos los ingresos brutos;
    // sin gate, un entrenador por ruta lo veía. Dueño en build y aquí.
    if (!AuthService().isOwner) return;
    final mes = mesHabanaActual();
    try {
      final desde = '$mes-01';
      final hasta = hoyHabanaIso();
      // 1.29 (Oleada 2, D-A2): misma migración que
      // «Ingresos del período» — consultas de rango en
      // vez de los cuatro espejos enteros en memoria.
      final filas = await filasIngresoPeriodo(desde, hasta);
      final resumen = resumenIngresos(filas, desde, hasta);
      final pagaron = await NominaCalc.clientesQuePagaronElMes(mes);
      if (mounted) {
        setState(() {
          _mes = mes;
          _resumen = resumen;
          _pagaron = pagaron;
          _errorCarga = null;
          _cargando = false;
        });
      }
    } catch (e) {
      // (136-802) antes el catch mudo pintaba el registro en
      // cero como si fuera un mes sin ingresos.
      if (mounted) {
        setState(() {
          _errorCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Registro mensual'),
          body: const Center(
              child: Padding(padding: EdgeInsets.all(AppEspacio.lg), child: Text('Solo el dueño puede ver esta pantalla.', textAlign: TextAlign.center))));
    }
    final r = _resumen;
    final md = r == null
        ? ''
        : resumenMensualMarkdown(mes: _mes, ingresos: r, pagaron: _pagaron);
    return Scaffold(
      appBar: appBarIron( 'Registro mensual'),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando registro mensual…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudo cargar el registro mensual',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
              : ListView(
                  padding: const EdgeInsets.all(AppEspacio.lg),
                  children: [
                    const Text(
                      'Visor de solo lectura. La copia maestra sigue siendo '
                  'el archivo Markdown que el dueño dicta: la app no '
                  'lo escribe ni lo modifica.',
                  style: AppTexto.secundario,
                ),
                const SizedBox(height: 12),
                if (r != null) ...[
                  // F2E-17 + F3B-29: primero la RESPUESTA —
                  // la tarjeta-resumen abre con el total
                  // del mes (el Total manda sobre la
                  // etiqueta del mes; dinero con fmtMonto
                  // de la casa) y el reparto por vía de
                  // cobro; el detalle por concepto queda
                  // plegado bajo «Ver detalle», sin repetir
                  // el titular.
                  Tarjeta(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_mes, style: AppTexto.secundario),
                        const SizedBox(height: 4),
                        Text('Total: ${fmtMonto(r.total)} CUP',
                            style: AppTexto.titulo),
                        const SizedBox(height: 8),
                        Text(
                            'Efectivo: ${fmtMonto(r.efectivo)} CUP',
                            style: AppTexto.cuerpo),
                        Text(
                            'Transferencia: ${fmtMonto(r.transferencia)} CUP',
                            style: AppTexto.cuerpo),
                        const SizedBox(height: 4),
                        Text('Pagaron el mes: $_pagaron',
                            style: AppTexto.cuerpo),
                      ],
                    ),
                  ),
                  // F3B-29: el detalle por concepto, solo
                  // si trae datos (conceptos en cero no se
                  // pintan, F2E-17) y sin repetir el total.
                  if (kConceptosC5
                      .any((c) => (r.porConcepto[c] ?? 0) > 0)) ...[
                    const SizedBox(height: 8),
                    Tarjeta(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppEspacio.lg,
                          vertical: AppEspacio.xs),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        childrenPadding:
                            const EdgeInsets.only(bottom: AppEspacio.sm),
                        title: const Text('Ver detalle',
                            style: AppTexto.cuerpo),
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                for (final c in kConceptosC5)
                                  if ((r.porConcepto[c] ?? 0) > 0)
                                    Text(
                                        '${c[0].toUpperCase()}${c.substring(1)}: '
                                        '${fmtMonto(r.porConcepto[c])} CUP',
                                        style: AppTexto.cuerpo),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  const Text(
                    'Altas/bajas: se dictan en el archivo maestro (la '
                    'app no guarda fecha de alta en el espejo y no '
                    'inventa el número).',
                    style: AppTexto.secundario,
                  ),
                  const SizedBox(height: 16),
                  BotonPrimario(
                    texto: 'Copiar resumen en Markdown',
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: md));
                      if (context.mounted) {
                        mostrarSnack(context, 'Resumen copiado. Pégalo en tu archivo.',
                            significado: SignificadoChip.exito);
                      }
                    },
                    expandido: false,
                  ),
                ] else
                  // 1.25 T107: vacío con el estándar.
                  const EstadoVacio(
                    icono: Icons.book_rounded,
                    titulo: 'Sin datos del mes',
                    subtitulo:
                        'El registro se arma con los cobros y '
                        'gastos del mes: aún no hay ninguno.',
                  ),
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// H5
// ---------------------------------------------------------------------------

/// F3B-29: la respuesta de Copia en una frase — la
/// tarjeta-resumen que abre la pantalla: si la última
/// copia está verificada y cuándo se hizo. El registro
/// va de nueva a vieja: la última copia es la primera
/// entrada. Sin copias, la frase lo dice y no inventa
/// fecha ni verificación. Pura.
({String titulo, String texto}) resumenCopiaSeguridad(
    List<Map<String, dynamic>> registro) {
  if (registro.isEmpty) {
    return (
      titulo: 'Aún no hay copias en este teléfono',
      texto: 'La primera copia que exportes quedará registrada aquí.',
    );
  }
  final ultima = registro.first;
  final fecha = fmtFecha('${ultima['fecha'] ?? ''}');
  if (ultima['verificada'] == true) {
    return (
      titulo: 'Copia verificada',
      texto: 'La última copia se hizo el $fecha y está verificada: '
          'abre y trae sus registros.',
    );
  }
  if (ultima['verificacion_error'] != null) {
    return (
      titulo: 'La última copia no se pudo verificar',
      texto: 'Se hizo el $fecha. Exporta una copia nueva o verifica '
          'la de esta sesión.',
    );
  }
  return (
    titulo: 'Última copia sin verificar',
    texto: 'Se hizo el $fecha y no consta su verificación.',
  );
}

class CopiaSeguridadScreen extends StatefulWidget {
  const CopiaSeguridadScreen({super.key});
  @override
  State<CopiaSeguridadScreen> createState() => _CopiaSeguridadScreenState();
}

/// P-GES-89 (B-07): fase ÚNICA y visible del flujo de la
/// copia — el texto del botón y su bloqueo salen de aquí,
/// no de banderas sueltas que podían contradecirse.
enum _FaseCopia { libre, esperandoSync, creando, verificando, compartiendo }

class _CopiaSeguridadScreenState extends State<CopiaSeguridadScreen> {
  int _pendientes = -1;

  /// P-GES-89 (B-06): carga inicial con estado REAL y error
  /// PROPIO por lectura (pendientes y registro son dos
  /// fuentes: cada una carga, falla y reintenta por su lado;
  /// «Exportar» queda deshabilitado hasta que ambas resuelven).
  bool _cargando = true;
  bool _errorPendientes = false;
  bool _errorRegistro = false;

  _FaseCopia _fase = _FaseCopia.libre;
  bool get _exportando => _fase != _FaseCopia.libre;
  bool get _verificando => _fase == _FaseCopia.verificando;

  /// Módulo 6 (1.19): trazabilidad de copias. Registro local (meta
  /// `copias_seguridad`, últimas 10): fecha, tamaño, versión,
  /// alcance y verificación. La copia en sí se comparte fuera; aquí
  /// queda el registro, no el archivo.
  List<Map<String, dynamic>> _registro = [];

  /// A10-21·m: el resumen de la tarjeta vive en el ESTADO
  /// (no se deriva en build): se refresca al cargar y tras
  /// cada operación que toca el registro, para que nunca
  /// pinte la foto de antes de operar.
  ({String titulo, String texto}) _resumen =
      resumenCopiaSeguridad(const []);

  void _refrescarResumen() {
    _resumen = resumenCopiaSeguridad(_registro);
  }

  /// Copia recién exportada en esta sesión, si sigue en disco:
  /// es la única verificable (abrirla y contar registros).
  File? _ultimaCopia;
  Map<String, int>? _ultimaVerificacion;

  /// Entrada del registro que corresponde a [_ultimaCopia] (panel
  /// Terra: la verificación marca ESTA entrada, no _registro[0],
  /// para no atribuirla a otra copia exportada entretanto).
  Map<String, dynamic>? _entradaVerificando;

  static const _tablasVerificar = [
    'clientes',
    'pagos',
    'pagos_diarios',
    'ventas_suplementos',
    'servicio_ventas',
  ];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // P-GES-89 (A-01/A-02): dos lecturas INDEPENDIENTES, cada
    // una con su estado: mientras cargan, «Exportar» está
    // deshabilitado (antes se podía exportar a mitad de la
    // lectura inicial y el registro recién leído pisaba la
    // entrada nueva); si una falla, lo dice ella, con su
    // reintento, sin disfrazarse de «—» ni de registro vacío.
    if (mounted) {
      setState(() {
        _cargando = true;
        _errorPendientes = false;
        _errorRegistro = false;
      });
    }
    final cargaPendientes = () async {
      try {
        final p = await LocalDb.instance.countPendingOps();
        if (mounted) setState(() => _pendientes = p);
      } catch (e) {
        AppLog.error('copia_seguridad', 'carga_pendientes_fallo',
            d: '$e');
        if (mounted) setState(() => _errorPendientes = true);
      }
    }();
    final cargaRegistro = () async {
      try {
        final raw = await LocalDb.instance.getMeta('copias_seguridad');
        if (raw != null && raw.isNotEmpty && mounted) {
          setState(() {
            _registro = (jsonDecode(raw) as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            _refrescarResumen();
          });
        }
      } catch (e) {
        AppLog.error('copia_seguridad', 'carga_registro_fallo',
            d: '$e');
        if (mounted) setState(() => _errorRegistro = true);
      }
    }();
    await Future.wait([cargaPendientes, cargaRegistro]);
    if (mounted) setState(() => _cargando = false);
  }

  /// P-GES-89 (A-03): guardar el registro DEVUELVE el
  /// desenlace — antes el catch vacío dejaba a la interfaz
  /// enseñando una entrada como persistida aunque la
  /// escritura en LocalDb hubiera fallado.
  Future<bool> _guardarRegistro() async {
    try {
      await LocalDb.instance
          .setMeta('copias_seguridad', jsonEncode(_registro));
      return true;
    } catch (e) {
      AppLog.error('copia_seguridad', 'guardar_registro_fallo',
          d: '$e');
      return false;
    }
  }

  String _tamano(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// F2E-17: los nombres internos de tabla no salen al
  /// dueño en snake_case: se traducen a su nombre común.
  String _nombreTablaCopia(String clave) {
    const nombres = {
      'clientes': 'Clientes',
      'pagos': 'Pagos',
      'gastos': 'Gastos',
      'suplementos': 'Suplementos',
      'inventario': 'Inventario',
      'turnos': 'Turnos',
      'sync_ops': 'Operaciones de sincronización',
    };
    return nombres[clave] ?? clave.replaceAll('_', ' ');
  }

  bool _esVieja(String? fechaIso) {
    if (fechaIso == null || fechaIso.length < 10) return true;
    try {
      final f = DateTime.parse(fechaIso.substring(0, 10));
      // Panel Terra (baja): nunca DateTime.now() crudo en lógica.
      return ahoraHabana().difference(f).inDays > 30;
    } catch (_) {
      return true;
    }
  }

  Future<void> _exportar() async {
    if (_fase != _FaseCopia.libre || _cargando) return;
    setState(() => _fase = _FaseCopia.creando);
    try {
      // 1.14 (M6.30): la copia en frío vive en exportarCopiaFria.
      final destino = await exportarCopiaFria(onEsperandoSync: () {
        if (mounted) setState(() => _fase = _FaseCopia.esperandoSync);
      });
      // A10-23·m: si la pantalla se desmontó durante la
      // exportación (larga), el flujo no sigue: sin esta
      // guarda acababa compartiendo con la pantalla muerta.
      if (!mounted) return;
      setState(() => _fase = _FaseCopia.verificando);
      final tamano = await destino.length();
      // 1.50 (A10-22·m): el registro de la operación va
      // AL FINAL, con su RESULTADO (ver abajo) — registrar
      // aquí solo movía el registro sin decir cómo acabó.
      // Módulo 6 (1.19): registrar la copia para trazabilidad.
      final entrada = <String, dynamic>{
        'fecha': isoHabana(ahoraHabana()),
        'tamano_bytes': tamano,
        'version': await VersionApp.leer(),
        'alcance': 'BD sin fotos',
        'verificada': false,
      };
      if (mounted) {
        setState(() {
          _registro = [entrada, ..._registro].take(10).toList();
          _refrescarResumen();
          _ultimaCopia = destino;
          _ultimaVerificacion = null;
          _entradaVerificando = entrada;
        });
      }
      // W6 (1.20): la copia se VERIFICA al exportarla,
      // antes de compartirla — abrirla y contar sus tablas.
      // Si la verificación falla, el dueño decide si la
      // comparte de todos modos; el fallo queda registrado.
      var compartir = true;
      try {
        final conteos = await _conteosDeCopia(destino);
        entrada['verificada'] = true;
        entrada['registros'] = conteos;
        if (mounted) {
          setState(() {
            _ultimaVerificacion = conteos;
            _refrescarResumen();
          });
        }
      } catch (e) {
        entrada['verificacion_error'] = '$e';
        if (mounted) setState(_refrescarResumen);
        if (mounted) {
          compartir = await DialogoApp.confirmar(
            context,
            titulo: 'Copia sin verificar',
            mensaje: 'La copia se creó, pero no se pudo '
                'verificar: ${mensajeErrorAmable(e)}\n\n¿Compartirla de todos modos?',
            aceptar: 'Compartir igual',
            cancelar: 'No compartir',
            icono: Icons.warning_amber_rounded,
            peligro: true,
          );
        }
      }
      // A10-23·m: tampoco se comparte si la pantalla murió
      // durante la verificación o el diálogo de «sin
      // verificar».
      if (!mounted) return;
      // P-GES-89 (A-06): el registro anota el RESULTADO de
      // compartir (compartida / hoja cancelada / no
      // compartida) — antes la entrada nacía sin destino y
      // «quedó registrada» no decía si salió del teléfono.
      if (compartir) {
        if (mounted) setState(() => _fase = _FaseCopia.compartiendo);
        final resultado = await Share.shareXFiles([XFile(destino.path)],
            text:
                'Copia de seguridad Iron Body Gym (solo BD, sin fotos).');
        entrada['compartida'] =
            resultado.status == ShareResultStatus.success;
        entrada['compartir_resultado'] = resultado.status.name;
      } else {
        entrada['compartida'] = false;
        entrada['compartir_resultado'] = 'no_compartida';
        if (mounted) {
          mostrarSnack(context,
              'Copia guardada en el teléfono, sin compartir.',
              significado: SignificadoChip.alerta);
        }
      }
      // El registro se guarda DESPUÉS de compartir, ya con el
      // resultado anotado; si la escritura falla, se dice.
      if (!await _guardarRegistro() && mounted) {
        mostrarSnack(context,
            'La copia se creó, pero su registro no se pudo guardar en este teléfono.',
            significado: SignificadoChip.alerta);
      }
      // A10-22·m: la acción de mantenimiento se registra
      // CON su resultado final (compartida, hoja
      // cancelada o no compartida; y si quedó verificada).
      await registrarAccionMantenimiento('f5_exportar_copia', {
        'pendientes_al_exportar': _pendientes,
        'resultado': '${entrada['compartir_resultado'] ?? 'ok'}',
        'verificada': entrada['verificada'] == true,
      });
    } catch (e) {
      // A10-22·m: el FALLO también se registra como
      // resultado de la operación (best-effort: registrar
      // nunca debe tapar el error original).
      try {
        await registrarAccionMantenimiento('f5_exportar_copia', {
          'pendientes_al_exportar': _pendientes,
          'resultado': 'fallo',
        });
      } catch (_) {}
      if (mounted) {
        mostrarSnack(context, 'No se pudo exportar: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) {
        setState(() => _fase = _FaseCopia.libre);
      }
    }
  }

  /// Módulo 6 (1.19): verificar que la copia abre y cuántos
  /// registros trae en las tablas principales. Solo en sesión: la
  /// copia compartida fuera ya no está en este teléfono.
  /// Panel Terra (alta): la copia que se verifica es la RECIÉN
  /// creada (las 5 tablas existen en el esquema actual), así que
  /// cualquier tabla que no se pueda contar es FALLO, no «tabla
  /// ausente»: una verificación con cero tablas contadas nunca se
  /// marca como verificada.
  /// W6 (1.20): núcleo de la verificación de una copia —
  /// la abre en solo lectura y cuenta las tablas
  /// principales. Devuelve los conteos o lanza StateError
  /// con el motivo. Lo comparten la verificación manual y
  /// la automática al exportar.
  Future<Map<String, int>> _conteosDeCopia(File copia) async {
    if (!await copia.exists()) {
      throw StateError('La copia ya no está en este teléfono');
    }
    final db = await openDatabase(copia.path, readOnly: true);
    final conteos = <String, int>{};
    final fallos = <String>[];
    try {
      for (final t in _tablasVerificar) {
        try {
          final r =
              await db.rawQuery('SELECT COUNT(*) AS n FROM $t');
          conteos[t] = (r.first['n'] as num?)?.toInt() ?? 0;
        } catch (_) {
          fallos.add(t);
        }
      }
    } finally {
      await db.close();
    }
    if (fallos.isNotEmpty) {
      throw StateError(
          'No se pudieron contar: ${fallos.join(', ')}');
    }
    if (conteos.isEmpty) {
      throw StateError('La copia no trajo registros contables');
    }
    return conteos;
  }

  Future<void> _verificar() async {
    final copia = _ultimaCopia;
    if (copia == null || _fase != _FaseCopia.libre) return;
    // P-GES-89: la verificación nueva LIMPIA el resultado
    // anterior al empezar — si esta falla, no queda visible
    // la tarjeta de éxito de la anterior como si fuera suya.
    setState(() {
      _fase = _FaseCopia.verificando;
      _ultimaVerificacion = null;
    });
    try {
      final conteos = await _conteosDeCopia(copia);
      // A10-22·m: con su resultado.
      await registrarAccionMantenimiento('f5_verificar_copia',
          {'registros': conteos, 'resultado': 'ok'});
      if (mounted) {
        setState(() {
          _ultimaVerificacion = conteos;
          final entrada = _entradaVerificando;
          if (entrada != null) {
            entrada['verificada'] = true;
            entrada['registros'] = conteos;
            entrada.remove('verificacion_error');
          }
          _refrescarResumen();
        });
      }
      if (!await _guardarRegistro() && mounted) {
        mostrarSnack(context,
            'Verificada, pero el registro no se pudo guardar en este teléfono.',
            significado: SignificadoChip.alerta);
      }
    } catch (e) {
      // A10-22·m: la verificación fallida también queda
      // registrada como resultado de la operación.
      try {
        await registrarAccionMantenimiento(
            'f5_verificar_copia', {'resultado': 'fallo'});
      } catch (_) {}
      final entrada = _entradaVerificando;
      if (entrada != null) {
        entrada['verificada'] = false;
        entrada['verificacion_error'] = '$e';
        await _guardarRegistro();
      }
      if (mounted) {
        mostrarSnack(context, 'No se pudo verificar: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _fase = _FaseCopia.libre);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Copia de seguridad'),
          body: const Center(
              child: Padding(padding: EdgeInsets.all(AppEspacio.lg), child: Text('Solo el dueño puede ver esta pantalla.', textAlign: TextAlign.center))));
    }
    return Scaffold(
      appBar: appBarIron( 'Copia de seguridad'),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          // F3B-29: primero la respuesta — la tarjeta-
          // resumen (copia verificada y su fecha) abre la
          // pantalla; el detalle va debajo. Mientras la
          // carga inicial no resuelve, no se afirma nada.
          if (!_cargando) ...[
            Builder(builder: (context) {
              // A10-21·m: el resumen sale del ESTADO
              // (_resumen), refrescado al cargar y tras
              // operar — no se deriva en build.
              final res = _resumen;
              return Tarjeta(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(res.titulo, style: AppTexto.subtitulo),
                    const SizedBox(height: 4),
                    Text(res.texto, style: AppTexto.secundario),
                  ],
                ),
              );
            }),
            const SizedBox(height: 16),
          ],
          Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(kAvisoCopiaFria, style: AppTexto.cuerpo),
                const SizedBox(height: 8),
                // P-GES-89 (B-06): el contador dice su estado —
                // cargando, error con reintento o la cifra.
                if (_cargando)
                  const Text('Leyendo operaciones pendientes…',
                      style: AppTexto.cuerpo)
                else if (_errorPendientes)
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                            'Operaciones pendientes: no se pudieron leer.',
                            style: AppTexto.cuerpo),
                      ),
                      TextButton(
                        onPressed: _cargar,
                        child: const Text('Reintentar'),
                      ),
                    ],
                  )
                else
                  Text(
                    'Operaciones pendientes de subir ahora: '
                    '$_pendientes',
                    style: AppTexto.cuerpo,
                  ),
                const SizedBox(height: 4),
                const Text(
                  'La copia incluye solo la base de datos, sin fotos '
                  'personales (las fotos ya viven en el servidor). No '
                  'hay botón de restaurar en esta versión.',
                  style: AppTexto.secundario,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // (1.36 H-B4 136-863) exportar, verificar y compartir
          // son pasos distintos: el botón dice en cuál está.
          BotonPrimario(
            // P-GES-89 (B-07): el texto sale de la FASE única.
            texto: switch (_fase) {
              _FaseCopia.esperandoSync =>
                'Esperando a la sincronización…',
              _FaseCopia.creando => 'Creando la copia…',
              _FaseCopia.verificando => 'Verificando la copia…',
              _FaseCopia.compartiendo => 'Compartiendo…',
              _FaseCopia.libre => 'Exportar copia',
            },
            cargando: _exportando,
            // P-GES-89 (A-02): deshabilitado mientras la
            // carga inicial no ha resuelto ambas fuentes.
            onPressed: (_exportando || _cargando) ? null : _exportar,
          ),
          if (_errorRegistro) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Expanded(
                  child: Text(
                      'El registro de copias no se pudo leer.',
                      style: AppTexto.secundario),
                ),
                TextButton(
                  onPressed: _cargar,
                  child: const Text('Reintentar'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          const Text(
            'Al exportar, la copia se verifica sola antes de '
            'ofrecer compartirla.',
            style: AppTexto.secundario,
          ),
          if (_ultimaCopia != null) ...[
            const SizedBox(height: 12),
            // F2E-18: verificar es la secundaria que es —
            // no compite con la primaria recién ejecutada.
            BotonSecundario(
              texto: _verificando
                  ? 'Verificando…'
                  : 'Verificar esta copia (abre y cuenta registros)',
              expandido: false,
              onPressed:
                  (_verificando || _exportando) ? null : _verificar,
            ),
          ],
          if (_ultimaVerificacion != null) ...[
            const SizedBox(height: 12),
            // F3B-29: el detalle de tablas de la
            // verificación va plegado bajo «Ver detalle»;
            // la tarjeta dice el desenlace, no la lista.
            Tarjeta(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.lg, vertical: AppEspacio.xs),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding:
                    const EdgeInsets.only(bottom: AppEspacio.sm),
                title: const Text('Copia verificada: abre y trae',
                    style: AppTexto.subtitulo),
                subtitle: const Text('Ver detalle',
                    style: AppTexto.secundario),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final e in _ultimaVerificacion!.entries)
                          Text(
                              '${_nombreTablaCopia(e.key)}: '
                              '${e.value} ${e.value == 1 ? 'registro' : 'registros'}',
                              style: AppTexto.cuerpo),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          // F3B-29: el vacío «aún no hay copias» vive en
          // la tarjeta-resumen de arriba — aquí no se
          // repite el titular.
          if (_registro.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Copias anteriores (registro, no archivo)',
                style: AppTexto.subtitulo),
            const SizedBox(height: 8),
            for (final r in _registro)
              Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                child: Tarjeta(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${fmtFecha('${r['fecha'] ?? ''}')} · '
                        '${_tamano((r['tamano_bytes'] as num?)?.toInt() ?? 0)} · '
                        '${r['version'] ?? ''}',
                        style: AppTexto.cuerpo,
                      ),
                      Text(
                        '${r['alcance'] ?? ''}'
                        '${_esVieja('${r['fecha'] ?? ''}') ? ' · Copia vieja (+30 días)' : ''}',
                        style: AppTexto.secundario,
                      ),
                      const SizedBox(height: AppEspacio.xs),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ChipEstado.semantico(
                          texto: r['verificada'] == true
                              ? 'Verificada'
                              : r['verificacion_error'] != null
                                  ? 'Verificación fallida'
                                  : 'Sin verificar',
                          significado: r['verificada'] == true
                              ? SignificadoChip.exito
                              : r['verificacion_error'] != null
                                  ? SignificadoChip.error
                                  : SignificadoChip.neutral,
                        ),
                      ),
                      if (r['registros'] is Map)
                        Text(
                          'Registros: ${(r['registros'] as Map).entries.map((e) => '${_nombreTablaCopia('${e.key}')} ${e.value}').join(' · ')}',
                          style: AppTexto.secundario,
                        ),
                      // P-GES-89 (A-06): el resultado de
                      // compartir queda en la entrada.
                      if (r['compartir_resultado'] != null)
                        Text(
                          r['compartida'] == true
                              ? 'Compartida fuera del teléfono'
                              : 'No salió del teléfono '
                                  '(${r['compartir_resultado']})',
                          style: AppTexto.secundario,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
