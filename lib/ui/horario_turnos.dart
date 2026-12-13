// lib/ui/horario_turnos.dart
// v1.4.1 (Pieza 5): horario semanal de entrenadores por turno.
// Qué entrenador cubre cada franja (mañana/tarde) cada día. La app de
// clientes lo muestra como respaldo SOLO dentro de la ventana actual
// cuando no hay un turno abierto en vivo (la apertura real manda).
//
// Se guarda como ajuste 'horario_turnos' (op de sync, offline-first,
// mismo patrón que los precios): el servidor lo valida con
// validar_horario_turnos, viaja en sync_estado.ajustes y lo lee
// autenticar en la app de clientes. El nombre sale de un selector
// controlado (usuarios APK conocidos + asignaciones vigentes), nunca
// de texto libre. Domingo cerrado (sin filas) y sábado sin tarde,
// como prohíbe el validador del servidor.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../turno_service.dart';
import '../turnos_resolucion.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';

class HorarioTurnosScreen extends StatefulWidget {
  const HorarioTurnosScreen({super.key});

  @override
  State<HorarioTurnosScreen> createState() => _HorarioTurnosScreenState();
}

class _HorarioTurnosScreenState extends State<HorarioTurnosScreen> {
  static const _nombres = [
    '',
    'Lunes',
    'Martes',
    'Miércoles',
    'Jueves',
    'Viernes',
    'Sábado',
    'Domingo',
  ];

  bool _cargando = true;
  bool _guardando = false;
  List<String> _entrenadores = [];
  // 1.25 T119 (F3-11): la carga de usuarios podía fallar en
  // silencio y los selectores quedaban solo con «Sin asignar»
  // como si no hubiera entrenadores; ahora se avisa. Y la
  // foto inicial de las selecciones permite avisar al salir
  // con cambios sin guardar.
  bool _usuariosNoCargaron = false;
  // 1.36 H-B3 (136-780): la lectura del PATRÓN guardado
  // falló — guardar encima pisaría el patrón real con el
  // de por defecto, así que el guardado se bloquea.
  bool _errorLecturaPatron = false;
  // 1.36 H-B3 (136-780): la lista de usuarios SÍ cargó
  // pero no dejó ningún asignable (todos dueño/admin o
  // bloqueados): es un estado distinto del fallo de
  // lectura y se dice distinto.
  bool _sinAsignables = false;
  // 1.36 H-B3 (136-784): el error de guardado también
  // vive inline sobre los días, no solo en el snack.
  String? _errorGuardado;
  Map<int, Map<String, String?>> _inicial = {};

  bool get _hayCambios {
    // 1.36 H-C2 (136-781): durante la carga _inicial aún
    // está vacío y _sel ya se está poblando: no hay
    // cambios DEL USUARIO que proteger todavía.
    if (_cargando) return false;
    for (final d in _sel.keys) {
      for (final f in _sel[d]!.keys) {
        if (_sel[d]![f] != _inicial[d]?[f]) return true;
      }
    }
    return false;
  }

  /// día ISO (1-6) -> franja -> entrenador asignado (null = sin asignar).
  /// El día 6 (sábado) NO tiene clave 'tarde': ni se carga ni se
  /// serializa, como exige el contrato (corrección del panel S4).
  // 1.50 (A9d-20): el esqueleto canónico se construye FRESCO
  // en cada carga (antes _sel era un mapa único que _cargar
  // poblaba sin resetear: una clave ausente en la recarga —
  // p. ej. tras pulsar Reintentar en el mismo State —
  // conservaba el entrenador anterior como asignación
  // fantasma y _inicial la bendecía para el guardado).
  static Map<int, Map<String, String?>> _selVacia() => {
        for (var d = 1; d <= 5; d++) d: {'manana': null, 'tarde': null},
        6: {'manana': null},
      };

  Map<int, Map<String, String?>> _sel = _selVacia();

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// Forma visible canónica de un nombre: recortado y con la
  /// primera letra en mayúscula ("duany" -> "Duany").
  static String _visible(String bruto) {
    final n = bruto.trim();
    if (n.length <= 1) return n.toUpperCase();
    return '${n[0].toUpperCase()}${n.substring(1)}';
  }

  Future<void> _cargar() async {
    // Asignaciones vigentes en crudo (del espejo de ajustes).
    final crudas = <(int, String, String)>[];
    var patronFallo = false;
    try {
      final aj = await LocalDb.instance.getAjustes();
      final h = aj['horario_turnos'];
      // P-GES-60: un patrón guardado con FORMA inválida
      // (día fuera de 1..7, franja desconocida, nombre que
      // no es texto, tarde de sábado…) activa el MISMO
      // bloqueo que el fallo de lectura: lo que el editor
      // no puede representar sin perderlo no se pisa.
      if (h != null && !patronTurnosFormaValida(h)) {
        patronFallo = true;
        AppLog.error('horario_turnos', 'patron_forma_invalida',
            d: '$h');
      }
      if (h is Map) {
        h.forEach((dia, franjas) {
          final d = int.tryParse('$dia');
          if (d == null || franjas is! Map) return;
          franjas.forEach((franja, nombre) {
            final n = '$nombre'.trim();
            // El sábado no tiene tarde: ni siquiera se carga.
            if (n.isEmpty || (d == 6 && franja == 'tarde')) return;
            crudas.add((d, '$franja', n));
          });
        });
      }
    } catch (e) {
      // 1.36 H-B3 (136-780): antes el catch era mudo y el
      // guardado quedaba habilitado sobre el patrón por
      // defecto — guardar pisaba el patrón real.
      patronFallo = true;
      AppLog.error('horario_turnos', 'leer_patron_fallo', d: '$e');
    }

    // UNA normalización de identidad para usuarios y asignaciones
    // (panel S4): clave en minúsculas -> forma visible. Primero los
    // usuarios APK conocidos; las asignaciones se remapean al mismo
    // canon, así "duany" asignado y "Duany" de usuario son la MISMA
    // opción y el valor del desplegable siempre está en sus items.
    final canon = <String, String>{};
    String registrar(String bruto) =>
        canon.putIfAbsent(bruto.trim().toLowerCase(),
            () => _visible(bruto));
    var usuariosOk = false;
    var asignables = 0;
    try {
      final raw = await LocalDb.instance.getMeta('usuarios_apk');
      if (raw != null && raw.isNotEmpty) {
        usuariosOk = true;
        for (final u in jsonDecode(raw) as List) {
          final m = Map<String, dynamic>.from(u as Map);
          // F3-11: el mismo filtro de asignables que las
          // suplencias (turno_abrir): fuera dueño/admin y
          // usuarios bloqueados — el patrón no debe poder
          // asignar un turno al dueño ni a un bloqueado.
          // 1.50 (A9d-22): por el predicado ÚNICO
          // (usuarioApkExcluidoDeTurnos) y con lectura de
          // nombre tolerante, sin casts.
          if (usuarioApkExcluidoDeTurnos(m)) continue;
          final nom = '${m['nombre'] ?? ''}'.trim();
          final base = nom.isNotEmpty
              ? nom
              : '${m['username'] ?? ''}';
          if (base.trim().isNotEmpty) {
            registrar(base);
            asignables++;
          }
        }
      }
    } catch (_) {}
    // 1.50 (A9d-20): la población parte del esqueleto
    // fresco: lo que la fuente ya no trae queda en null,
    // no en el valor de la carga anterior.
    final nueva = _selVacia();
    for (final (d, franja, nombre) in crudas) {
      // 1.36 H-B3 (136-780): validar día 1..6 y franja
      // permitida ANTES de registrar — una asignación con
      // día 7 o franja «noche» colaba su nombre en el canon
      // y aparecía como entrenador asignable.
      if (!nueva.containsKey(d) || !nueva[d]!.containsKey(franja)) {
        continue;
      }
      nueva[d]![franja] = registrar(nombre);
    }
    _sel = nueva;

    if (mounted) {
      setState(() {
        // 1.36 H-B3 (136-783): orden alfabético — el orden
        // ya no depende del orden guardado en ajustes.
        _entrenadores = canon.values.toList()
          ..sort((a, b) =>
              a.toLowerCase().compareTo(b.toLowerCase()));
        _usuariosNoCargaron = !usuariosOk;
        _errorLecturaPatron = patronFallo;
        _sinAsignables = usuariosOk && asignables == 0;
        _inicial = {
          for (final e in _sel.entries)
            e.key: Map<String, String?>.from(e.value),
        };
        _cargando = false;
      });
    }
  }

  // 1.50 (A9d-28): guarda SÍNCRONA de reentrada del
  // guardado (la de _guardando es de pintado y llega con
  // el setState): un segundo toque no duplica la op.
  bool _guardandoSync = false;

  Future<void> _guardar() async {
    if (_guardandoSync) return;
    _guardandoSync = true;
    try {
      await _guardarInterno();
    } finally {
      _guardandoSync = false;
    }
  }

  Future<void> _guardarInterno() async {
    // 1.36 H-B3 (136-780): con la lectura del patrón
    // fallida, guardar pisaría el patrón real con el de
    // por defecto — bloqueado hasta recargar bien.
    if (_errorLecturaPatron) {
      setState(() => _errorGuardado =
          'No se puede guardar: la lectura del patrón guardado falló. '
          'Sal y vuelve a entrar para recargarlo.');
      return;
    }
    // P-GES-60: FOTO INMUTABLE de lo que se guarda, tomada
    // antes de cualquier await. El payload, el espejo y la
    // nueva foto inicial salen de ESTA copia — nunca de
    // _sel re-leído tras los awaits — y los selectores
    // quedan congelados mientras _guardando (ver
    // _selectorFranja): lo que se ve es lo que se guarda.
    final foto = <int, Map<String, String?>>{
      for (final e in _sel.entries)
        e.key: Map<String, String?>.unmodifiable(e.value),
    };
    final mapa = <String, dynamic>{};
    foto.forEach((dia, franjas) {
      final limpio = <String, String>{};
      franjas.forEach((franja, nombre) {
        if (nombre != null && nombre.isNotEmpty) {
          limpio[franja] = nombre;
        }
      });
      if (limpio.isNotEmpty) mapa['$dia'] = limpio;
    });
    setState(() => _guardando = true);
    // P-GES-60: FASE 1 — encolar la op. Si esto falla, no
    // se guardó NADA (ni op ni espejo): el error es del
    // guardado entero.
    try {
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'ajuste',
        payload: {'clave': 'horario_turnos', 'valor': mapa},
      );
    } catch (e) {
      // SL-11 (G12-8): nada crudo a pantalla — mensaje amable
      // de la casa y la excepción a la bitácora.
      AppLog.error('horario_turnos', 'guardar_patron_fallo', d: '$e');
      if (mounted) {
        // 1.36 H-B3 (136-784): el error queda TAMBIÉN
        // inline sobre los días (el snack se va y el
        // motivo se perdía).
        setState(() => _errorGuardado =
            'No se pudo guardar el horario: ${mensajeErrorAmable(e)}');
        mostrarSnack(context,
            'No se pudo guardar el horario: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
      if (mounted) setState(() => _guardando = false);
      return;
    }
    // P-GES-60: FASE 2 — actualizar el espejo local
    // (patrón de precios), SEPARADA de la fase 1: la op ya
    // está encolada y viajará; si el espejo falla aquí, el
    // guardado NO es un fracaso — la copia local se pondrá
    // al día con la próxima sincronización y se dice así,
    // sin fingir que no se guardó.
    var espejoFallo = false;
    try {
      final aj = await LocalDb.instance.getAjustes();
      aj['horario_turnos'] = mapa;
      await LocalDb.instance.setAjustes(aj);
    } catch (e) {
      espejoFallo = true;
      AppLog.error('horario_turnos', 'guardar_patron_espejo_fallo',
          d: '$e');
    }
    // Lo guardado (la foto) pasa a ser la foto inicial: el
    // pop no debe disparar el aviso de cambios sin guardar.
    _inicial = {
      for (final e in foto.entries)
        e.key: Map<String, String?>.from(e.value),
    };
    if (mounted) {
      setState(() {
        _errorGuardado = null;
        _guardando = false;
      });
      mostrarSnack(
          context,
          espejoFallo
              ? 'Horario guardado; la copia de '
                  'este teléfono se actualizará al sincronizar'
              : 'Horario de turnos guardado',
          significado: SignificadoChip.exito);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Patrón semanal'),
        // 1.36 H-B3 (136-782): estado de la casa con icono
        // y tipografía (antes un Text pelado centrado).
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo el dueño',
          subtitulo:
              'Solo el dueño puede configurar el horario de turnos.',
        ),
      );
    }
    // F3-11: salir con cambios sin guardar pide confirmación
    // (antes se perdían en silencio).
    // 1.50 (A9d-28): con un guardado EN CURSO no se sale:
    // canPop lo frena y el diálogo de «sin guardar» ni se
    // ofrece (la foto ya viaja al servidor).
    return PopScope(
      canPop: !_guardando && !_hayCambios,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _guardando) return;
        final salir = await DialogoApp.confirmar(
          context,
          titulo: 'Cambios sin guardar',
          mensaje:
              'Tienes cambios en el patrón semanal que aún no se han guardado.',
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
      appBar: appBarIron(
        // DES-TU-01 (1.38): la pantalla se llama como su
        // puerta («Patrón semanal» en el hub de turnos):
        // el nombre dice lo que la pantalla ES.
        'Patrón semanal',
      ),
      // F2B-16: Guardar con peso de acción principal en barra
      // inferior, tamaño estable, y el estado «sucio» visible
      // en su propio rótulo («Guardar cambios» / «Sin cambios»).
      bottomNavigationBar: _cargando
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                    AppEspacio.sm, AppEspacio.lg, AppEspacio.md),
                child: FilledButton(
                  onPressed: (_guardando ||
                          _errorLecturaPatron ||
                          !_hayCambios)
                      ? null
                      : _guardar,
                  child: _guardando
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2),
                        )
                      : Text(_hayCambios
                          ? 'Guardar cambios'
                          : 'Sin cambios'),
                ),
              ),
            ),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando horario…')
          : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                Text(
                  'Quién cubre cada turno según el plan semanal. La app '
                  'de clientes lo muestra solo cuando no hay un turno '
                  'abierto en vivo a esa hora; la apertura real manda.',
                  style: AppTexto.secundario.copyWith(color: AppColores.textoSecundario(context)),
                ),
                if (_usuariosNoCargaron) ...[
                  const SizedBox(height: 12),
                  Tarjeta(
                    color: AppColores.alerta.withValues(alpha: 0.12),
                    child: Row(
                      children: [
                        // 1.36 H-B3 (136-782): token con
                        // contexto (fuera alertaOscuro fijo).
                        Icon(Icons.warning_amber_rounded,
                            color: AppColores.alertaTexto(context)),
                        const SizedBox(width: AppEspacio.sm),
                        Expanded(
                          child: Text(
                            'No se pudo cargar la lista de entrenadores: '
                            'los selectores solo muestran las asignaciones '
                            'ya guardadas. Sincroniza y vuelve a entrar.',
                            style: AppTexto.secundario,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                // 1.36 H-B3 (136-780): estados que antes se
                // confundían con el fallo de lectura o con
                // el patrón por defecto.
                if (_errorLecturaPatron) ...[
                  const SizedBox(height: 12),
                  Tarjeta(
                    color: AppColores.error.withValues(alpha: 0.10),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline_rounded,
                            color: AppColores.errorTexto(context)),
                        const SizedBox(width: AppEspacio.sm),
                        const Expanded(
                          child: Text(
                            'No se pudo leer el patrón guardado '
                            '(o su forma no es válida): '
                            'el guardado está bloqueado para no '
                            'pisarlo.',
                            style: AppTexto.secundario,
                          ),
                        ),
                        // F2B-16: salida EN la tarjeta, sin
                        // «sal y vuelve a entrar».
                        TextButton(
                          onPressed: _cargar,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_sinAsignables) ...[
                  const SizedBox(height: 12),
                  Tarjeta(
                    child: Row(
                      children: [
                        Icon(Icons.info_rounded,
                            color: AppColores.textoSecundario(context)),
                        const SizedBox(width: AppEspacio.sm),
                        const Expanded(
                          child: Text(
                            'La lista de usuarios cargó, pero no '
                            'hay entrenadores asignables (solo '
                            'cuentas de dueño/administración o '
                            'bloqueadas).',
                            style: AppTexto.secundario,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_errorGuardado != null) ...[
                  const SizedBox(height: 12),
                  Tarjeta(
                    color: AppColores.error.withValues(alpha: 0.10),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline_rounded,
                            color: AppColores.errorTexto(context)),
                        const SizedBox(width: AppEspacio.sm),
                        Expanded(
                          child: Text(_errorGuardado!,
                              style: AppTexto.secundario),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                for (var d = 1; d <= 6; d++) _tarjetaDia(d),
                // F3-30: componentes de la casa (antes Card
                // de Material con Colors.red crudo).
                Tarjeta(
                  child: ListTile(
                    // F2B-16: el domingo cerrado es un ESTADO,
                    // no un error — fuera el rojo.
                    leading: Icon(Icons.block_rounded,
                        color: AppColores.textoSecundario(context)),
                    title: const Text('Domingo'),
                    subtitle: const Text('Cerrado — sin turnos'),
                  ),
                ),
              ],
            ),
      ),
    );
  }

  Widget _tarjetaDia(int dia) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _nombres[dia],
              style: AppTexto.titulo,
            ),
            const Divider(),
            _selectorFranja(dia, 'manana', 'Mañana'),
            if (dia == 6)
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Text('Sin franja de tarde los sábados',
                    style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
              )
            else
              _selectorFranja(dia, 'tarde', 'Tarde'),
          ],
        ),
      ),
    );
  }

  Widget _selectorFranja(int dia, String franja, String etiqueta) {
    final valor = _sel[dia]![franja];
    return Row(
      children: [
        // 1.36 H-B3 (136-782): ancho flexible — los 64 dp
        // fijos cortaban «Mañana» con texto grande.
        Flexible(
          child: Text(etiqueta,
              overflow: TextOverflow.ellipsis,
              style: AppTexto.secundario.copyWith(color: AppColores.textoSecundario(context))),
        ),
        const SizedBox(width: AppEspacio.sm),
        Expanded(
          flex: 3,
          child: SelectorIron<String?>(
            valor: valor,
            // F2B-16: el panel dice DÍA y franja («Lunes · Mañana»).
            tituloPanel: '${_nombres[dia]} · $etiqueta',
            opciones: [
              const OpcionSelector<String?>(null, 'Sin asignar'),
              for (final n in _entrenadores)
                OpcionSelector<String?>(n, n),
            ],
            // P-GES-60: selectores CONGELADOS durante el
            // guardado — lo que se ve mientras se guarda es
            // exactamente la foto que se está guardando.
            alCambiar: _guardando
                ? null
                : (v) => setState(() => _sel[dia]![franja] = v),
          ),
        ),
      ],
    );
  }
}
