import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../localdb.dart';
import '../negocio.dart' show fmtMonto, parsearMontoTeclado;
import '../tipos_pago.dart';
import '../servicios.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'skeleton.dart';
import '../app_log.dart';

/// 1.31 (Oleada de Mejoras · «Precios y comisión» como zona
/// propia): los precios de la dosis, la dosis con agua y el
/// agua, con la comisión, salen de la antigua pantalla de
/// Administración de Servicios a su propia pantalla — es la
/// quinta zona del hub «Servicios» y donde el aviso del
/// diálogo de venta manda («Servicios → Precios y comisión»).
/// El guardado POR GRUPO (1.30 D5, UI130-17) se conserva
/// intacto: mismas claves, misma validación, misma clave
/// legacy que sigue al efectivo, mismo estado por grupo.
class ServiciosPreciosScreen extends StatefulWidget {
  const ServiciosPreciosScreen({super.key});

  @override
  State<ServiciosPreciosScreen> createState() =>
      _ServiciosPreciosScreenState();
}

class _ServiciosPreciosScreenState
    extends State<ServiciosPreciosScreen> {
  bool _cargando = true;
  // SL-7 (G06-1): el fallo de carga se VE (EstadoError con
  // Reintentar, el patrón de la pantalla principal); antes la
  // pantalla caía en los precios vacíos en silencio.
  bool _errorCarga = false;
  ({double sinAgua, double conAgua, double agua, double comision})?
      _precios;
  // Ítem 7: un controlador por clave precio_<producto>_<método> y el
  // estado de cada interruptor activo_<producto>_<método>.
  static const _stemsPrecio = ['racion', 'combo', 'agua'];
  final _precioCtrl = <String, TextEditingController>{
    for (final s in _stemsPrecio)
      for (final m in const ['efectivo', 'transferencia'])
        '${s}_$m': TextEditingController(),
  };
  final _activoMet = <String, bool>{
    for (final s in _stemsPrecio)
      for (final m in const ['efectivo', 'transferencia'])
        '${s}_$m': true,
  };
  final _comisionCtrl = TextEditingController();
  // 1.30 D5 (UI130-17): foto base de cada grupo de precios al
  // cargar (para el estado «Cambios sin guardar» en vivo) y la
  // hora del último guardado por grupo («Guardado · hh:mm»).
  // El guardado es POR GRUPO: cada tarjeta de producto guarda
  // solo sus claves, con la semántica del guardado único de
  // antes (diff contra lo vigente resuelto; la legacy sigue
  // al efectivo).
  final _basePrecio = <String, double>{};
  final _baseActivo = <String, bool>{};
  double? _baseComision;
  final _guardadoEn = <String, String>{};

  // P-GES-88: UN solo grupo guardándose a la vez (mientras
  // tanto, campos, interruptores, botones y salida quedan
  // bloqueados), errores POR CAMPO bajo el campo exacto y
  // generación de carga (una respuesta vieja no pisa la foto
  // de una más nueva ni los borradores en curso).
  String? _guardando;
  int _cargaGen = 0;
  final _erroresCampo = <String, String>{};


  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    for (final c in _precioCtrl.values) {
      c.dispose();
    }
    _comisionCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) setState(() => _errorCarga = true);
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    // P-GES-88 (B-09): se lee TODO primero en variables
    // temporales y se aplica en UN setState; la generación
    // descarta cargas superadas (una respuesta vieja ya no
    // sobrescribe borradores ni fotos de una más nueva).
    final gen = ++_cargaGen;
    final precios = await preciosServicios();
    final ajustes = await LocalDb.instance.getAjustes();
    if (!mounted || gen != _cargaGen) return;
    final textos = <String, String>{};
    final activos = <String, bool>{};
    final baseP = <String, double>{};
    final baseA = <String, bool>{};
    for (final s in _stemsPrecio) {
      final tipo = _tipoDeStem(s);
      for (final m in const ['efectivo', 'transferencia']) {
        textos['${s}_$m'] =
            _textoMonto(precioServicioMetodo(ajustes, tipo, m));
        activos['${s}_$m'] = metodoServicioActivo(ajustes, tipo, m);
        baseP['${s}_$m'] = precioServicioMetodo(ajustes, tipo, m);
        baseA['${s}_$m'] = metodoServicioActivo(ajustes, tipo, m);
      }
    }
    setState(() {
      _precios = precios;
      // Ítem 7: los campos nacen con los valores RESUELTOS
      // vigentes (lo que publica el servidor), no con claves
      // sueltas — como nacían en la pantalla de Administración.
      // 1.30 D5 (UI130-17): la foto base del estado por grupo
      // es lo recién cargado (lo vigente resuelto).
      textos.forEach((k, v) => _precioCtrl[k]!.text = v);
      _activoMet.addAll(activos);
      _basePrecio.addAll(baseP);
      _baseActivo.addAll(baseA);
      _comisionCtrl.text = _textoMonto(precios.comision);
      _baseComision = precios.comision;
      _erroresCampo.clear();
      _cargando = false;
      _errorCarga = false;
    });
  }

  /// P-GES-88 (B-10): texto de un monto sin decimales si es
  /// entero; si no, hasta dos decimales recortando ceros —
  /// la base conserva el valor exacto (antes toStringAsFixed(0)
  /// abría precios con decimales como «Cambios sin guardar»).
  // F2B-01: un solo formateador de dinero (fmtMonto de la casa).
  String _textoMonto(double v) => fmtMonto(v);

  /// P-GES-88 (A-01): el refresco manual es la ÚNICA vía que
  /// recarga todo; con cambios sin guardar en cualquier grupo
  /// lo dice y pide confirmación antes de descartarlos.
  /// 1.50 A8c-27: ¿hay cambios sin guardar en algún grupo
  /// o en la comisión? Es el MISMO criterio que usa
  /// [_actualizar] para pedir confirmación al refrescar.
  bool get _hayCambiosSinGuardar =>
      _stemsPrecio.any(_grupoSucio) || _comisionSucia;

  /// 1.50 A8c-27: salida con cambios sin guardar — diálogo
  /// descartar / seguir editando; sin cambios, la salida
  /// es inmediata (PopScope deja pasar).
  Future<void> _confirmarSalida() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: '¿Descartar los cambios sin guardar?',
        iconoTitulo: Icons.arrow_back_rounded,
        contenido: const Text(
            'Hay precios o la comisión con cambios sin guardar. '
            'Si sales ahora, lo tecleado se pierde.'),
        acciones: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Seguir editando'),
          ),
          BotonPrimario(
            texto: 'Descartar',
            expandido: false,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.of(context).pop();
  }

  Future<void> _actualizar() async {
    final haySucios = _hayCambiosSinGuardar;
    if (haySucios) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo: '¿Descartar los cambios sin guardar?',
          iconoTitulo: Icons.refresh_rounded,
          contenido: const Text(
              'Hay precios o la comisión con cambios sin guardar. '
              'Actualizar recarga los valores guardados y descarta '
              'lo tecleado.'),
          acciones: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            BotonPrimario(
              texto: 'Actualizar',
              expandido: false,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _cargar();
  }

  void _aviso(String msg, {bool error = false}) {
    if (!mounted) return;
    mostrarSnack(context, msg,
        significado:
            error ? SignificadoChip.error : SignificadoChip.neutral);
  }

  String _tipoDeStem(String stem) => stem == 'racion'
      ? 'dosis_sin_agua'
      : stem == 'combo'
          ? 'dosis_con_agua'
          : 'agua_suelta';

  /// 1.49 (A8c-15): parseo de monto de campo en UN sitio —
  /// antes la misma expresión (trim + coma→punto + tryParse)
  /// se copiaba en seis sitios de esta pantalla. Es la base
  /// para resolver en un solo punto cualquier cambio de
  /// regla de parseo (c-26).
  // 20×20 T5 · m088-02: el parser es el ÚNICO de la casa
  // (parsearMontoTeclado): «1.500»/«1,500» = mil
  // quinientos en precios y comisión — el reemplazo
  // coma→punto los leía como 1.5 (factor 1000 silencioso).
  double? _parseMontoCampo(String texto) =>
      parsearMontoTeclado(texto);

  String _horaHabana() {
    final h = ahoraHabana();
    return '${h.hour.toString().padLeft(2, '0')}:'
        '${h.minute.toString().padLeft(2, '0')}';
  }

  /// ¿El grupo [stem] difiere de su foto base (lo cargado)?
  /// Un texto no numérico cuenta como cambio (al guardar,
  /// caerá en la validación de siempre).
  bool _grupoSucio(String stem) {
    for (final m in const ['efectivo', 'transferencia']) {
      final v = _parseMontoCampo(_precioCtrl['${stem}_$m']!.text);
      if (v == null || !v.isFinite || v != _basePrecio['${stem}_$m']) {
        return true;
      }
      if (_activoMet['${stem}_$m'] != _baseActivo['${stem}_$m']) {
        return true;
      }
    }
    return false;
  }

  bool get _comisionSucia {
    final v = _parseMontoCampo(_comisionCtrl.text);
    return v == null || !v.isFinite || v != _baseComision;
  }

  /// 1.39 (Argón M3A-03b): el menor precio de DOSIS activo
  /// con precio > 0; null si ninguno. Es el techo real de
  /// la comisión: por encima de él, TODA venta de entrenador
  /// rebota en el payload (comisión > precio).
  /// P-GES-88 (A-04/B-06): el techo se calcula SOLO contra la
  /// FOTO GUARDADA (_basePrecio/_baseActivo), nunca contra
  /// los borradores de otras tarjetas: un precio tecleado y
  /// aún no guardado no puede ni subir ni bajar el techo.
  double? _menorPrecioDosisGuardado() {
    double? menor;
    for (final stem in const ['racion', 'combo']) {
      for (final m in const ['efectivo', 'transferencia']) {
        if (_baseActivo['${stem}_$m'] != true) continue;
        final v = _basePrecio['${stem}_$m'];
        if (v == null || !v.isFinite || v <= 0) continue;
        if (menor == null || v < menor) menor = v;
      }
    }
    return menor;
  }

  /// P-GES-88 (B-05): confirmación con el diff antiguo→nuevo
  /// ANTES de aplicar ningún guardado de esta pantalla. Sin
  /// confirmación no se encola nada.
  Future<bool> _confirmarCambios(
      String titulo, List<String> lineas) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: titulo,
        iconoTitulo: Icons.price_change_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 20×20 T3 · m088-03: las líneas de PRECIO
            // (las que mueven dinero, con su → y su CUP)
            // pesan más que las de activación — antes todo
            // el diff iba con el mismo peso visual.
            for (final l in lineas)
              Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.xs),
                child: Text(l,
                    style: l.contains('CUP')
                        ? AppTexto.subtitulo
                        : AppTexto.cuerpo),
              ),
          ],
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          BotonPrimario(
            texto: 'Guardar',
            expandido: false,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    return r == true;
  }

  /// 1.30 D5 (UI130-17): guardado POR GRUPO de un producto.
  /// La semántica es EXACTAMENTE la del guardado único
  /// anterior, acotada a las claves del grupo: diff contra lo
  /// vigente resuelto, la misma validación (dosis > 0; el
  /// agua admite 0) y la clave legacy que sigue al efectivo.
  Future<void> _guardarGrupoPrecios(String stem) async {
    // Ronda 3-9 #10: la pantalla ya bloquea a no-dueños en build;
    // esto frena un cambio de sesión a mitad.
    if (!AuthService().isOwner) return;
    // P-GES-88 (B-07): un solo grupo guardándose a la vez.
    if (_guardando != null) return;
    // 1.50 A8c-24: la marca se pone AL ENTRAR (antes quedaba
    // tras getAjustes/validación/confirmación: un doble toque
    // o una edición durante el guardado encolaba un precio y
    // la pantalla enseñaba otro como guardado) y baja en
    // finally, pase lo que pase dentro.
    setState(() => _guardando = stem);
    try {
      await _guardarGrupoPreciosInterno(stem);
    } finally {
      if (mounted) setState(() => _guardando = null);
    }
  }

  Future<void> _guardarGrupoPreciosInterno(String stem) async {
    final ajustes = await LocalDb.instance.getAjustes();
    final cambios = <String, num>{};
    // 1.50 A8c-24: foto validada del grupo — el posguardado
    // actualiza la base desde ESTA foto, no releyendo el
    // texto que el controlador tenga en ese momento.
    final snapshotPrecios = <String, double>{};
    final snapshotActivos = <String, bool>{};
    final tipo = _tipoDeStem(stem);
    // P-GES-88 (B-04): validación POR CAMPO — el error queda
    // bajo el campo exacto y se borra al editarlo, no en un
    // aviso genérico que no dice qué campo falla.
    final errores = <String, String>{};
    for (final m in const ['efectivo', 'transferencia']) {
      final clave = '${stem}_$m';
      final texto = _precioCtrl[clave]!.text.trim();
      final valorCrudo = _parseMontoCampo(texto);
      final valor =
          (valorCrudo != null && valorCrudo.isFinite) ? valorCrudo : -1;
      if (texto.isEmpty) {
        errores[clave] = 'Falta el precio.';
      } else if (valorCrudo == null || !valorCrudo.isFinite) {
        errores[clave] = 'No es un importe válido.';
      } else if (valor < 0) {
        errores[clave] = 'No puede ser negativo.';
      } else if (stem != 'agua' && valor <= 0) {
        errores[clave] = 'Las dosis deben costar más de 0.';
      }
      if (errores.containsKey(clave)) continue;
      snapshotPrecios[clave] = valor.toDouble();
      snapshotActivos[clave] = _activoMet[clave]!;
      if (valor != precioServicioMetodo(ajustes, tipo, m)) {
        cambios['servicio_precio_${stem}_$m'] = valor;
      }
      final activo = _activoMet['${stem}_$m']! ? 1 : 0;
      if (activo != (metodoServicioActivo(ajustes, tipo, m) ? 1 : 0)) {
        cambios['servicio_activo_${stem}_$m'] = activo;
      }
    }
    if (errores.isNotEmpty) {
      setState(() => _erroresCampo.addAll(errores));
      _aviso('Revisa los campos marcados', error: true);
      return;
    }
    // 1.39 (Argón M3A-03b): espejo del techo al guardar
    // PRECIOS de dosis: ningún precio activo nuevo puede
    // quedar por debajo de la comisión vigente (la venta
    // de entrenador rebotaría en el payload). El agua no
    // lleva comisión: fuera de este corte.
    // P-GES-88 (A-04): la «comisión vigente» de este corte es
    // la GUARDADA (_baseComision), no el borrador tecleado en
    // la tarjeta de comisión.
    if (stem != 'agua') {
      final comisionVigente = _baseComision ?? _precios?.comision;
      if (comisionVigente != null) {
        for (final m in const ['efectivo', 'transferencia']) {
          if (_activoMet['${stem}_$m'] != true) continue;
          final v =
              _parseMontoCampo(_precioCtrl['${stem}_$m']!.text);
          if (v != null && v.isFinite && v > 0 && v < comisionVigente) {
            // 20×20 T3 · m089-01: el bloqueo también MARCA
            // el campo culpable (antes solo el Snack): el
            // precio queda señalado hasta que se corrija.
            setState(() => _erroresCampo['${stem}_$m'] =
                'Por debajo de la comisión vigente '
                '(${comisionVigente.toStringAsFixed(0)} CUP): '
                'baja primero la comisión');
            _aviso(
                'Ese precio queda por debajo de la comisión '
                'vigente (${comisionVigente.toStringAsFixed(0)} '
                'CUP): baja primero la comisión',
                error: true);
            return;
          }
        }
      }
    }
    // Compatibilidad: el precio único legacy del producto sigue
    // al de EFECTIVO, para las versiones viejas aún instaladas.
    const legacyDe = {
      'racion': 'servicio_precio_sin_agua',
      'combo': 'servicio_precio_con_agua',
      'agua': 'servicio_precio_agua',
    };
    final ef = cambios['servicio_precio_${stem}_efectivo'];
    if (ef != null &&
        // Yunque 4 (L2-3, clase K6-3): lector tolerante —
        // el cast duro abortaba en silencio el guardado
        // del grupo si la clave legacy venía en texto.
        ef.toDouble() != montoAjusteTolerante(ajustes[legacyDe[stem]])) {
      cambios[legacyDe[stem]!] = ef;
    }
    if (cambios.isEmpty) {
      _aviso('Sin cambios');
      return;
    }
    // P-GES-88 (B-05): confirmación con el diff antiguo→nuevo
    // contra la FOTO GUARDADA, antes de encolar nada.
    final nombreGrupo = switch (stem) {
      'racion' => 'Dosis sin agua',
      'combo' => 'Dosis con agua',
      _ => 'Agua suelta',
    };
    final lineas = <String>[];
    for (final m in const ['efectivo', 'transferencia']) {
      final clave = '${stem}_$m';
      final nuevoPrecio = cambios['servicio_precio_$clave'];
      if (nuevoPrecio != null) {
        lineas.add('$nombreGrupo · ${m == 'efectivo' ? 'Efectivo' : 'Transferencia'}: '
            '${_textoMonto(_basePrecio[clave] ?? 0)} → ${_textoMonto(nuevoPrecio.toDouble())} CUP');
      }
      final nuevoActivo = cambios['servicio_activo_$clave'];
      if (nuevoActivo != null) {
        lineas.add('$nombreGrupo · Cobrar en ${m == 'efectivo' ? 'efectivo' : 'transferencia'}: '
            '${(_baseActivo[clave] ?? true) ? 'Sí' : 'No'} → ${nuevoActivo == 1 ? 'Sí' : 'No'}');
      }
    }
    // La marca _guardando ya la puso la entrada (1.50
    // A8c-24; antes 1.49 DIN2-4-16 (c) la ponía aquí, antes
    // del diálogo — con la marca tardía, dos toques abrían
    // dos diálogos seguidos y encolaban el mismo diff dos
    // veces).
    if (!await _confirmarCambios('¿Guardar estos precios?', lineas)) {
      return;
    }
    if (!mounted) return;
    // 1.39 G-A-41: red de error (patrón de Categorías 136-759):
    // si el guardado lanza, se avisa y el grupo SIGUE «Cambios
    // sin guardar» (no se marca guardado ni se recarga la base).
    try {
      await _aplicarCambiosAjustes(cambios);
    } catch (e) {
      AppLog.error('servicios_precios', 'guardar_grupo_fallo',
          d: '$e');
      _aviso('No se pudieron guardar los precios', error: true);
      return;
    }
    if (!mounted) return;
    // P-GES-88 (A-01): NADA de recargar la pantalla — la foto
    // base de ESTE grupo pasa a ser lo recién guardado y las
    // demás tarjetas conservan sus borradores intactos
    // (antes _cargar() sobrescribía TODOS los controladores).
    setState(() {
      for (final m in const ['efectivo', 'transferencia']) {
        final clave = '${stem}_$m';
        // 1.50 A8c-24: la base nueva es la foto VALIDADA y
        // encolada, no el texto actual del controlador (que
        // pudo cambiar durante el guardado).
        final v = snapshotPrecios[clave];
        if (v != null) _basePrecio[clave] = v;
        final a = snapshotActivos[clave];
        if (a != null) _baseActivo[clave] = a;
        _erroresCampo.remove(clave);
      }
      _guardadoEn[stem] = _horaHabana();
    });
    _aviso('Precios guardados en este teléfono · se sincronizarán'); // 1.49 DIN2-4-17 (c): el «guardado» es local hasta que el sync lo aplica — el rótulo ya no promete servidor.
  }

  /// 1.30 D5 (UI130-17): la comisión es su propio grupo, con
  /// su guardado — misma validación y misma clave de siempre.
  Future<void> _guardarComision() async {
    // Ronda 3-9 #10: solo el dueño (ver _guardarGrupoPrecios).
    if (!AuthService().isOwner) return;
    if (_guardando != null) return;
    final comisionCruda = _parseMontoCampo(_comisionCtrl.text);
    final comision =
        (comisionCruda != null && comisionCruda.isFinite) ? comisionCruda : -1;
    if (comision < 0) {
      setState(() => _erroresCampo['comision'] =
          'La comisión no es un importe válido.');
      _aviso('Revisa la comisión', error: true);
      return;
    }
    // 1.39 (Argón M3A-03b): techo de la comisión = el menor
    // precio de dosis activo. Sin este corte, guardar una
    // comisión mayor dejaba TODAS las ventas de entrenador
    // rebotando en el payload (comisión > precio) hasta que
    // alguien bajara la comisión a ciegas.
    // P-GES-88 (A-04/B-06): el techo sale SOLO de la foto
    // GUARDADA, nunca de borradores sin guardar de las
    // tarjetas de dosis.
    final menorDosis = _menorPrecioDosisGuardado();
    if (menorDosis != null && comision > menorDosis) {
      // 20×20 T3 · h7-02: el exceso queda como error
      // PERSISTENTE del campo de comisión (antes solo un
      // aviso transitorio): se ve hasta corregirlo y el
      // onChanged del campo lo limpia al teclear.
      setState(() => _erroresCampo['comision'] =
          'Supera el menor precio de dosis guardado '
          '(${menorDosis.toStringAsFixed(0)} CUP): ninguna '
          'venta de entrenador podría cobrarla.');
      _aviso(
          'La comisión supera el menor precio de dosis '
          'guardado (${menorDosis.toStringAsFixed(0)} CUP): '
          'ninguna venta de entrenador podría cobrarla',
          error: true);
      return;
    }
    final cambios = <String, num>{};
    final guardada = _baseComision ?? _precios?.comision;
    if (guardada != null && comision != guardada) {
      cambios['servicio_comision_dosis'] = comision;
    }
    if (cambios.isEmpty) {
      _aviso('Sin cambios');
      return;
    }
    // P-GES-88 (B-05): confirmación antiguo→nuevo.
    // DIN2-4-16 (c): la marca de guardado precede al diálogo,
    // como en el grupo de precios.
    setState(() => _guardando = 'comision');
    if (!await _confirmarCambios('¿Guardar esta comisión?', [
      'Comisión por dosis: ${_textoMonto((guardada ?? 0).toDouble())} → '
          '${_textoMonto(comision.toDouble())} CUP',
    ])) {
      if (mounted) setState(() => _guardando = null);
      return;
    }
    if (!mounted) return;
    // 1.39 G-A-41: misma red que el grupo de precios.
    try {
      await _aplicarCambiosAjustes(cambios);
    } catch (e) {
      AppLog.error('servicios_precios', 'guardar_comision_fallo',
          d: '$e');
      _aviso('No se pudo guardar la comisión', error: true);
      return;
    } finally {
      if (mounted) setState(() => _guardando = null);
    }
    if (!mounted) return;
    // P-GES-88 (A-01): sin recarga total — solo la foto de la
    // comisión se actualiza; los borradores de precios quedan.
    setState(() {
      _baseComision = comision.toDouble();
      _erroresCampo.remove('comision');
      _guardadoEn['comision'] = _horaHabana();
    });
    _aviso('Precios guardados en este teléfono · se sincronizarán'); // 1.49 DIN2-4-17 (c): el «guardado» es local hasta que el sync lo aplica — el rótulo ya no promete servidor.
  }

  /// El final común de todo guardado de ajustes de esta
  /// pantalla (era el final del guardado único): una op
  /// 'ajuste' por clave, la actualización optimista del
  /// espejo local (claves sueltas Y la estructura resuelta
  /// que leen los formularios) y el push.
  Future<void> _aplicarCambiosAjustes(Map<String, num> cambios) async {
    // 1.50 A8c-25: el lote es ATÓMICO de verdad — todas las
    // ops 'ajuste' y la actualización optimista del espejo
    // local corren en UNA transacción SQLite: o entra todo
    // o no entra nada. Antes se encolaba clave a clave con
    // compensación por ops inversas (que no podía compensar
    // una clave sin valor anterior) y el espejo se actualizaba
    // FUERA del try: un fallo a mitad dejaba medio lote de
    // precios/comisión sincronizando en silencio.
    final fotoPrevia = await LocalDb.instance.getAjustes();
    final aj = Map<String, dynamic>.from(fotoPrevia);
    for (final e in cambios.entries) {
      aj[e.key] = e.value;
    }
    final pubCrudo = aj['servicio_precios_metodo'];
    if (pubCrudo is Map) {
      final pub = Map<String, dynamic>.from(pubCrudo);
      aj['servicio_precios_metodo'] = pub;
      for (final e in cambios.entries) {
        final partes = e.key.split('_');
        if (partes.length == 4 && partes[0] == 'servicio') {
          final prodCrudo = pub[partes[2]];
          // 20×20 T5 · m090aa-02: si la estructura no
          // encaja, la clave suelta se actualiza pero la
          // estructura pública NO — antes ese salto era
          // silencioso y las dos fuentes podían divergir
          // sin rastro; ahora queda en bitácora.
          if (prodCrudo is! Map) {
            AppLog.error('servicios_precios',
                'estructura_metodo_sin_actualizar',
                d: e.key);
          }
          if (prodCrudo is Map) {
            final prod = Map<String, dynamic>.from(prodCrudo);
            pub[partes[2]] = prod;
            prod[partes[1] == 'precio'
                ? partes[3]
                : 'activo_${partes[3]}'] = e.value;
          }
        }
      }
    }
    final d = await LocalDb.instance.db;
    await d.transaction((txn) async { // ironbody-allow:localdb-en-tx A8c-25: queueOp(txn:) y setAjustes(executor:) corren SOBRE este ejecutor, sin abrir otra conexión
      for (final e in cambios.entries) {
        await LocalDb.instance.queueOp( // ironbody-allow:localdb-en-tx corre sobre el txn de la transacción abierta arriba (A8c-25)
          opUuid: const Uuid().v4(),
          tipo: 'ajuste',
          payload: {'clave': e.key, 'valor': e.value},
          txn: txn,
        );
      }
      await LocalDb.instance.setAjustes(aj, executor: txn); // ironbody-allow:localdb-en-tx corre sobre el txn de la transacción abierta arriba (A8c-25)
    });
    SyncEngine.instance.push();
  }

  /// El estado de un grupo de precios: «Cambios sin guardar»
  /// en alerta mientras difiere de su foto base, o la hora de
  /// su último guardado en esta visita a la pantalla.
  Widget _estadoGrupo(String clave, bool sucio) {
    if (sucio) {
      // P-GES-95: el texto de estado usa el rol *Texto
      // resuelto por tema, no el color de relleno.
      return Text('Cambios sin guardar',
          style: AppTexto.metadato.copyWith(
              color: AppColores.alertaTexto(context),
              fontWeight: FontWeight.w600));
    }
    final hora = _guardadoEn[clave];
    if (hora == null) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.check_rounded, size: 14, color: AppColores.exito),
        const SizedBox(width: 4),
        Text('Guardado · $hora',
            style: AppTexto.metadato
                .copyWith(color: AppColores.textoSecundario(context))),
      ],
    );
  }

  /// 1.49 (A8c-14): campo de precio de UN método — antes
  /// _tarjetaGrupoPrecio copiaba el bloque campo+etiqueta
  /// para efectivo y para transferencia.
  Widget _campoPrecioMetodo(String stem, String metodo) {
    final clave = '${stem}_$metodo';
    final nombre = metodo == 'efectivo' ? 'Efectivo' : 'Transferencia';
    return CampoMoneda(
      // F2B-12: el método apagado se ve en su campo.
      etiqueta: _activoMet[clave]! ? nombre : '$nombre (apagado)',
      controller: _precioCtrl[clave]!,
      // P-GES-88 (B-04): el error vive bajo el campo exacto
      // y se borra al editarlo.
      errorText: _erroresCampo[clave],
      onChanged: (_) => setState(() => _erroresCampo.remove(clave)),
    );
  }

  /// 1.49 (A8c-14): interruptor de UN método (el par de
  /// SwitchListTile de la tarjeta, en un sitio).
  Widget _switchMetodo(String stem, String metodo, String titulo) {
    final clave = '${stem}_$metodo';
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(titulo),
        value: _activoMet[clave]!,
        // P-GES-88 (B-07): bloqueado mientras un grupo se
        // está guardando.
        onChanged: _guardando != null
            ? null
            : (v) => setState(() => _activoMet[clave] = v),
      ),
    );
  }

  Widget _tarjetaGrupoPrecio(String titulo, String stem) {
    return Tarjeta(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titulo, style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.sm),
          // 20×20 T2 · m087-03 + m090b-01: cada método va
          // como BLOQUE — su interruptor junto a su campo —
          // y el campo del método APAGADO se pliega (el
          // interruptor queda a la vista para encenderlo;
          // el campo sin método activo era espacio muerto
          // permanente). Antes: los dos campos en una fila
          // arriba y los dos interruptores a lo ancho
          // debajo, separados de su campo y repitiendo el
          // método. (1.30 D5: el Material transparente de
          // cada interruptor se conserva en _switchMetodo.)
          _switchMetodo(stem, 'efectivo', 'Cobrar en efectivo'),
          if (_activoMet['${stem}_efectivo']!)
            _campoPrecioMetodo(stem, 'efectivo'),
          _switchMetodo(
              stem, 'transferencia', 'Cobrar por transferencia'),
          if (_activoMet['${stem}_transferencia']!)
            _campoPrecioMetodo(stem, 'transferencia'),
          // F2B-12: ambos métodos apagados = invendible, y se
          // anuncia EN la tarjeta, no al final de la pantalla.
          if (!_activoMet['${stem}_efectivo']! &&
              !_activoMet['${stem}_transferencia']!)
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Text(
                'Sin métodos activos: este producto no se puede vender.',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.errorTexto(context),
                    fontWeight: FontWeight.bold),
              ),
            ),
          Row(
            children: [
              Expanded(child: _estadoGrupo(stem, _grupoSucio(stem))),
              // DES-TI-07 (aprobada por Jc 2026-11-21): el
              // «Guardar» de un grupo limpio nace apagado; se
              // enciende al primer cambio (el estado ya
              // distinguía «Cambios sin guardar»).
              // P-GES-88 (B-07): mientras CUALQUIER grupo se
              // guarda, todos los «Guardar» se apagan.
              FilledButton(
                onPressed: _grupoSucio(stem) && _guardando == null
                    ? () => _guardarGrupoPrecios(stem)
                    : null,
                child: Text(_guardando == stem
                    ? 'Guardando…'
                    : 'Guardar'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // 1.30 D5 (UI130-17): la antigua megatarjeta de «Precios y
  // comisión» se reparte en una tarjeta por grupo, cada una
  // con su guardado y su estado. La carga es la misma
  // (_cargar) y el guardado conserva la semántica del único
  // (ver _guardarGrupoPrecios y _guardarComision).
  Widget _seccionPrecios() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Precios y comisión', style: AppTexto.titulo),
        const SizedBox(height: AppEspacio.sm),
        _tarjetaGrupoPrecio('Dosis', 'racion'),
        const SizedBox(height: AppEspacio.sm),
        _tarjetaGrupoPrecio('Dosis con agua', 'combo'),
        const SizedBox(height: AppEspacio.sm),
        _tarjetaGrupoPrecio('Agua', 'agua'),
        const SizedBox(height: AppEspacio.sm),
        Tarjeta(
          padding: const EdgeInsets.all(AppEspacio.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Comisión', style: AppTexto.subtitulo),
              const SizedBox(height: AppEspacio.sm),
              CampoMoneda(
                etiqueta: 'Comisión por dosis',
                controller: _comisionCtrl,
                errorText: _erroresCampo['comision'],
                onChanged: (_) =>
                    setState(() => _erroresCampo.remove('comision')),
              ),
              // P-GES-88 (B-06): el techo de la comisión,
              // calculado contra la foto GUARDADA, a la vista.
              if (_menorPrecioDosisGuardado() != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppEspacio.xs),
                  child: Text(
                    'Techo: la comisión no puede superar el menor '
                    'precio de dosis guardado '
                    '(${_textoMonto(_menorPrecioDosisGuardado()!)} CUP).',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.textoSecundario(context)),
                  ),
                ),
              const SizedBox(height: AppEspacio.sm),
              Row(
                children: [
                  Expanded(
                      child: _estadoGrupo('comision', _comisionSucia)),
                  // DES-TI-07: como los grupos — apagado en
                  // limpio, activo al primer cambio.
                  FilledButton(
                    onPressed: _comisionSucia && _guardando == null
                        ? _guardarComision
                        : null,
                    child: Text(_guardando == 'comision'
                        ? 'Guardando…'
                        : 'Guardar'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.sm),
        // 20×20 T2 · m091-02: el pie de ayuda va PLEGADO
        // (la ayuda ocasional no ocupa pie permanente; el
        // aviso CRÍTICO de invendible ya vive en su tarjeta
        // por F2B-12, no mezclado aquí).
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: const Text('Ayuda: precios en 0 y métodos',
              style: AppTexto.secundario),
          children: [
            Text(
              'Agua en 0 = precio sin fijar (no se puede vender suelta). '
              'Comisión en 0 = sin comisión. La comisión se paga con la '
              'nómina del mes. Apagar ambos métodos de un producto lo '
              'deja invendible (la Cuenta a la Casa no se afecta).',
              style: AppTexto.metadato
                  .copyWith(color: AppColores.textoSecundario(context)),
            ),
          ],
        ),
      ],
    );
  }


  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Precios y comisión'),
        body: const Center(
            child: Text('Solo el dueño fija los precios.')),
      );
    }
    // 1.50 A8c-27: PopScope SOLO interpone el diálogo
    // cuando hay cambios sin guardar; sin cambios, salir
    // es inmediato.
    return PopScope(
      // P-GES-88: mientras un grupo se guarda, la salida
      // sigue bloqueada en silencio, como el resto de la UI.
      canPop: !_hayCambiosSinGuardar && _guardando == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _guardando == null) _confirmarSalida();
      },
      child: Scaffold(
      appBar: appBarIron(
        'Precios y comisión',
        acciones: [
          IconButton(
            tooltip: 'Actualizar',
            icon: const Icon(Icons.refresh_rounded),
            // P-GES-88 (A-01): actualizar con borradores sin
            // guardar pide confirmación — antes el refresco
            // sobrescribía TODOS los controladores en silencio.
            onPressed: _guardando != null ? null : _actualizar,
          ),
        ],
      ),
      body: _cargando
          ? const SkeletonAjustes(grupos: 4)
          : _errorCarga
              ? EstadoError(
                  titulo: 'No se pudieron cargar los precios',
                  detalle:
                      // F2B-23: la carga es de espejos LOCALES — su causa
                      // real no es la conexión.
                      'No se pudo leer la copia local de este teléfono: vuelve a intentarlo.',
                  onReintentar: _cargar,
                )
              : ListView(
                  padding: const EdgeInsets.all(AppEspacio.lg),
                  children: [_seccionPrecios()],
                ),
      ),
    );
  }
}
