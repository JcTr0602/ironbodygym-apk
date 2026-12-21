/// v1.13.0 (Bloque 4, D4): sección «Medidas» de la ficha del cliente.
///
/// Filas INMUTABLES (nunca se editan: una corrección es una fila
/// nueva). El registro viaja por la op `registrar_medicion_cliente`
/// (CHECK 80, otra vía) y baja por el espejo `cliente_mediciones`.
/// La lectura combina espejo + ops pendientes del propio teléfono.
/// Gate: permiso `can_record_measurements` (el dueño siempre puede).
/// Si el permiso se revoca con la op en cola, el servidor la rechaza
/// de forma NO bloqueante (nunca atasca la cola).
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../errores_sync.dart';
import '../mediciones_cliente.dart';
import '../negocio.dart' show fmtFecha;
import '../permisos_entrenador.dart';
import 'componentes.dart';
import 'dialogo_medicion.dart';
import 'diseno.dart';
import 'grafico_metrica.dart';

/// Nombre legible de cada métrica para chips y gráficos.
// 1.50 (B2b-11): kNombreMetrica/nombreMetrica viven ahora
// en mediciones_cliente.dart (capa de datos), compartidos
// con el diálogo unificado de medición.

/// Valor con un decimal y coma, como pinta la ficha.
/// 1.49 (A6c-16): la definición vive en grafico_metrica
/// (fmtMedidaUnDecimal), compartida con pestana_progreso.
String _fmtMedida(double v) => fmtMedidaUnDecimal(v);

class TarjetaMedidas extends StatefulWidget {
  final int clienteId;

  /// 1.28 (M4-B3): mediciones ya leídas por la ficha (su
  /// _cargar las necesita para el resumen). Si vienen, la
  /// tarjeta NO reescanea el espejo al abrir: dos escaneos
  /// completos por apertura era el coste de R3M4-H6.
  final List<Map<String, dynamic>>? medidasIniciales;

  /// 1.39 (Argón M2-14): aviso de que se registró una
  /// medida nueva. La ficha lo usa para recargar su
  /// propio estado (la tarjeta «Última medida» y el chip
  /// «Sin mediciones» de «Qué le falta» son estado de la
  /// ficha y quedaban viejos hasta salir y volver).
  final VoidCallback? onMedidaRegistrada;

  /// E3-F (F-A · REDISENO_FICHA_TARJETAS §1.4): la puerta
  /// a la pantalla de Progreso vive al PIE de esta
  /// tarjeta («Ver progreso completo ›»). Sustituye a la
  /// antigua tarjeta «Última medida: …», que repetía el
  /// último dato de esta misma tarjeta disfrazada de
  /// puerta. Null = sin pie (la tarjeta se usa igual).
  final VoidCallback? onVerProgreso;

  const TarjetaMedidas(
      {super.key,
      required this.clienteId,
      this.medidasIniciales,
      this.onMedidaRegistrada,
      this.onVerProgreso});

  @override
  State<TarjetaMedidas> createState() => _TarjetaMedidasState();
}

class _TarjetaMedidasState extends State<TarjetaMedidas> {
  List<Map<String, dynamic>> _medidas = [];
  bool _cargando = true;
  // 20×20 T3 · S03-160: versión de la foto aceptada por
  // didUpdateWidget — una carga en vuelo con la versión
  // vieja no pisa la foto nueva al volver.
  int _versionFoto = 0;
  // 1.36 H-B2 (136-554): fallo de carga visible con reintento
  // (antes un error de lectura dejaba la tarjeta en «sin
  // medidas» o cargando para siempre).
  bool _errorCarga = false;
  // 1.28 (M4-A12): registro en curso — dos toques abrían
  // dos diálogos y registraban la fila dos veces.
  bool _registrando = false;
  // Los deltas de la última medición se memoizan por
  // identidad de la lista (136-210).
  List<Map<String, dynamic>>? _medidasMemoDeltas;
  Map<String, double?>? _deltasMemo;

  Map<String, double?> _deltasVigentes() {
    if (identical(_medidas, _medidasMemoDeltas) &&
        _deltasMemo != null) {
      return _deltasMemo!;
    }
    final d = deltasUltimaMedicion(_medidas);
    _medidasMemoDeltas = _medidas;
    _deltasMemo = d;
    return d;
  }
  @override
  void initState() {
    super.initState();
    final iniciales = widget.medidasIniciales;
    if (iniciales != null) {
      _medidas = iniciales;
      _cargando = false;
    } else {
      _cargar();
    }
  }

  @override
  void didUpdateWidget(TarjetaMedidas oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 20×20 T3 · S03-157: si cambia el CLIENTE, las
    // medidas del anterior se descartan y se carga el
    // nuevo — antes la tarjeta podía conservar las
    // medidas del cliente anterior.
    if (oldWidget.clienteId != widget.clienteId) {
      setState(() {
        _medidas = widget.medidasIniciales ?? [];
        _cargando = widget.medidasIniciales == null;
        _errorCarga = false;
      });
      if (widget.medidasIniciales == null) _cargar();
      return;
    }
    // La ficha recargó y trae una foto IGUAL O MÁS NUEVA
    // (nunca más corta: una foto vieja no pisa el registro
    // local recién hecho que esta tarjeta ya recargó).
    final nuevas = widget.medidasIniciales;
    if (nuevas != null &&
        !identical(nuevas, oldWidget.medidasIniciales)) {
      // 1.36 H-C1 (136-553): una lista MÁS CORTA se acepta
      // cuando no es una foto vieja: si conserva la
      // medición local más reciente (mismo id y mismo
      // instante), lo que falta son filas BORRADAS y la
      // foto es la vigente. La foto vieja —anterior al
      // registro local recién hecho— no trae esa fila y
      // se sigue descartando.
      var aceptar = nuevas.length >= _medidas.length;
      if (!aceptar && _medidas.isNotEmpty) {
        final ultimaLocal = _medidas.first;
        aceptar = nuevas.any((n) =>
            '${n['medicion_id'] ?? ''}' ==
                '${ultimaLocal['medicion_id'] ?? ''}' &&
            '${n['creado_en'] ?? ''}' ==
                '${ultimaLocal['creado_en'] ?? ''}');
      }
      if (aceptar) {
        // S03-160: la foto aceptada sube la versión —
        // cualquier _cargar en vuelo queda viejo.
        _versionFoto++;
        setState(() {
          _medidas = nuevas;
          _cargando = false;
        });
      }
    }
  }

  Future<void> _cargar() async {
    // 20×20 T3 · S03-160: una carga que vuelve tarde NO
    // pisa una foto más nueva ya aceptada por
    // didUpdateWidget durante la espera — la versión de
    // la foto manda: si cambió mientras se cargaba, el
    // resultado viejo se descarta.
    final versionAlSalir = _versionFoto;
    // 1.36 H-B2 (136-554): try/catch con EstadoError+reintento.
    try {
      final m = await medicionesClienteLocal(widget.clienteId);
      if (mounted && versionAlSalir == _versionFoto) {
        setState(() {
          _medidas = m;
          _cargando = false;
          _errorCarga = false;
        });
      }
    } catch (_) {
      if (mounted && versionAlSalir == _versionFoto) {
        setState(() {
          _cargando = false;
          _errorCarga = true;
        });
      }
    }
  }

  bool get _puedeRegistrar =>
      AuthService().isOwner ||
      PermisosEntrenador().canRecordMeasurements;

  Future<void> _registrar() async {
    if (_registrando) return;
    _registrando = true;
    try {
      await _registrarFlujo();
    } finally {
      _registrando = false;
    }
  }

  Future<void> _registrarFlujo() async {
    // 1.29 (D-B1-08, defecto destapado por su propio test):
    // el diálogo es un StatefulWidget DUEÑO de los
    // controladores (regla de la casa). Antes se creaban
    // aquí y se disponían en cuanto showDialog resolvía —
    // pero la ruta aún se estaba desmontando y sus campos
    // se reconstruían una última vez contra controladores
    // ya dispuestos («used after being disposed») y con un
    // alto absurdo. Ahora el diálogo los dispone en su
    // propio dispose, cuando ya no queda ningún campo.
    // 1.50 (B2b-11): el diálogo es el UNIFICADO de la casa
    // (dialogo_medicion.dart), el mismo que usa Progreso:
    // las 7 métricas, sin notas y sin peso exigido.
    // 20×20 T3 · S03-163: si algún campo no parseó, el
    // diálogo se REABRE con todo lo tecleado (lo válido
    // como valor y lo descartado como texto crudo) y el
    // error puesto — corregir es tocar solo el campo
    // malo, no reteclear la medición entera ni perder
    // lo que sí valía en un aviso sin recuperación.
    ResultadoDialogoMedicion? res;
    var iniciales = const <String, double>{};
    var inicialesTexto = const <String, String>{};
    String? errorInicial;
    while (true) {
      res = await showDialog<ResultadoDialogoMedicion>(
        context: context,
        builder: (ctx) => DialogoMedicionUnificado(
          titulo: 'Registrar medida',
          campos: kMetricasMedicion.keys.toList(),
          iniciales: iniciales,
          inicialesTexto: inicialesTexto,
          errorInicial: errorInicial,
          ayuda: 'Escribe al menos una medida. Las filas no se '
              'editan: si te equivocas, registra otra fila '
              'corregida.',
        ),
      );
      if (res == null || !mounted) return;
      if (res.descartadas.isEmpty) break;
      iniciales = res.medidas;
      inicialesTexto = res.descartadasTexto;
      errorInicial = 'No se guardó: ${res.descartadas.join(', ')}'
          ' — corrige el valor o déjalo vacío.';
    }
    final medidas = res.medidas;
    final descartadas = res.descartadas;
    if (medidas.isEmpty && descartadas.isNotEmpty) {
      // Nada parseó: la verdad es que nada se guardó, y el
      // aviso nombra los campos (no el genérico «escribe al
      // menos una medida» de cuando todo venía vacío).
      if (mounted) {
        mostrarSnack(context,
            descartadas.length == 1
                ? '${descartadas.first} no se guardó: revisa el valor.'
                : 'Nada se guardó: revisa ${descartadas.join(', ')}.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    try {
      await registrarMedicionCliente(
          clienteId: widget.clienteId, medidas: medidas);
      await _cargar();
      // 1.39 (Argón M2-14): la ficha se entera del
      // registro para refrescar su resumen y sus chips.
      widget.onMedidaRegistrada?.call();
      if (mounted) {
        if (descartadas.isEmpty) {
          mostrarSnack(context, 'Medida registrada.', significado: SignificadoChip.exito);
        } else {
          mostrarSnack(context,
              descartadas.length == 1
                  ? 'Medida registrada. Ojo: ${descartadas.first} no se guardó: revisa el valor.'
                  : 'Medida registrada. Ojo: no se guardaron ${descartadas.join(', ')}: revisa los valores.',
              significado: SignificadoChip.alerta);
        }
      }
    } catch (e) {
      if (mounted) {
        mostrarSnack(context, mensajeErrorAmable(e), significado: SignificadoChip.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Medidas', style: AppTexto.titulo),
              ),
              if (_puedeRegistrar)
                TextButton.icon(
                  onPressed: _registrar,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Registrar medida'),
                ),
            ],
          ),
          if (_cargando)
            // 1.36 H-B2 (136-558): la carga se anuncia a
            // accesibilidad con su nombre.
            // 1.50 (B2b-10): también se VE — spinner con su
            // texto al lado, no un indicador huérfano.
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
              child: Semantics(
                label: 'Cargando medidas',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: AppEspacio.sm),
                    Text('Cargando medidas…',
                        style: AppTexto.secundario),
                  ],
                ),
              ),
            )
          else if (_errorCarga && _medidas.isEmpty)
            EstadoError(
              titulo: 'No se pudieron cargar las medidas',
              onReintentar: () {
                setState(() => _cargando = true);
                _cargar();
              },
            )
          else if (_medidas.isEmpty)
            // 1.50 (B2b-10): el vacío pasa a EstadoVacio de
            // SECCIÓN (sinMarco: true — sigue siendo una
            // tarjeta dentro de la ficha, no una pantalla) y
            // su acción «Registrar medida» solo existe si
            // _puedeRegistrar, como el botón de la cabecera.
            EstadoVacio(
              icono: Icons.monitor_weight_rounded,
              titulo: 'Sin medidas registradas todavía',
              subtitulo: 'La primera medición abre el '
                  'historial de progreso de este cliente.',
              sinMarco: true,
              textoAccion: _puedeRegistrar ? 'Registrar medida' : null,
              onAccion: _puedeRegistrar ? _registrar : null,
            )
          else ...[
            // 1.28 (M4-B3): última medición DESTACADA, con
            // la variación de cada métrica contra la
            // anterior que la trae.
            const SizedBox(height: AppEspacio.sm),
            // 1.50 (B2b-11): la tarjeta queda en RESUMEN +
            // PUERTA — el gráfico de las 7 métricas y el
            // historial completo viven en Progreso, que ya
            // los absorbió enteros (series de pecho, cadera
            // y grasa incluidas). Aquí: última medición con
            // sus deltas y la puerta del pie.
            _ultimaDestacada(),
            // E3-F (F-A §1.4): el pie de la tarjeta es la
            // puerta a Progreso — una fila-puerta al pie,
            // no otra tarjeta con el último dato repetido.
            if (widget.onVerProgreso != null)
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                        color: AppColores.borde(context)
                            .withValues(alpha: 0.5)),
                  ),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: widget.onVerProgreso,
                    child: ConstrainedBox(
                      constraints:
                          const BoxConstraints(minHeight: 48),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text('Ver progreso completo',
                                style: AppTexto.cuerpo),
                          ),
                          Icon(Icons.chevron_right_rounded,
                              size: 20,
                              color: AppColores.textoSecundario(
                                  context)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// La medición más reciente en grande: fecha y cada
  /// métrica con su variación desde la anterior comparable
  /// (▲/▼ y la cifra; sin juicio: subir o bajar no es
  /// bueno ni malo por sí solo).
  Widget _ultimaDestacada() {
    final ultima = _medidas.first;
    final medidas = ultima['medidas'];
    final deltas = _deltasVigentes();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.naranja.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadio.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                    'Última medición · '
                    '${fmtFecha(ultima['fecha_medicion'] as String?)}',
                    style: AppTexto.subtitulo),
              ),
              if (ultima['espejado'] != true)
                const Text('por sincronizar',
                    style: AppTexto.secundario),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          if (medidas is Map)
            Wrap(
              spacing: AppEspacio.md,
              runSpacing: AppEspacio.xs,
              children: [
                for (final e in medidas.entries)
                  if ((e.value as num?) != null)
                    _chipMedida('${e.key}', (e.value as num).toDouble(),
                        deltas['${e.key}']),
              ],
            ),
        ],
      ),
    );
  }

  Widget _chipMedida(String clave, double valor, double? delta) {
    final unidad = kMetricasMedicion[clave]?.unidad ?? '';
    // 1.50 (B2b-10): el delta lleva su UNIDAD, como el
    // valor — «▲ 1,5» sin unidad no dice 1,5 de qué.
    final textoDelta = delta == null || delta == 0
        ? null
        : '${delta > 0 ? '▲' : '▼'} ${_fmtMedida(delta.abs())} $unidad';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${nombreMetrica(clave)} ${_fmtMedida(valor)} $unidad',
          style:
              AppTexto.cuerpo.copyWith(fontWeight: FontWeight.w700),
        ),
        if (textoDelta != null) ...[
          const SizedBox(width: 4),
          Text(textoDelta, style: AppTexto.secundario),
        ],
      ],
    );
  }
}

