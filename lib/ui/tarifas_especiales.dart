/// Pantalla D1 (todas las tarifas) y modal D6 (tarifas especiales).
///
/// Bloque 2 NÚCLEO, 1.10.0, Argón AMARILLO ajustes 1 y 3.
///
/// - D1: precios estándar + especiales activas, en un solo sitio.
/// - D6: otorgar / editar / revocar. El formulario pre-carga el valor
///   que ya tenía el otro método (ajuste 1): lo que se ve es lo que
///   queda; vaciar un método lo deja en null para ese método.
/// - Multi-cliente (Administración): el selector es solo visual; al
///   guardar se crea UNA fila por cliente (ajuste 1). Si algún método
///   pasaría de tener valor a null para algún cliente, se pide
///   confirmación listando los afectados.
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../sync.dart';
import '../tarifa_especial.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import '../app_log.dart';
import '../errores_sync.dart';

/// D1: todas las tarifas en una pantalla (estándar + especiales).
class TarifasScreen extends StatefulWidget {
  const TarifasScreen({super.key});
  @override
  State<TarifasScreen> createState() => _TarifasScreenState();
}

class _TarifasScreenState extends State<TarifasScreen> {
  var _cargando = true;
  // (136-802) triestado de carga con EstadoError y reintento.
  String? _errorCarga;
  Map<String, double> _precios = {};
  List<Map<String, dynamic>> _especiales = [];
  Map<int, String> _nombres = {};

  @override
  void initState() {
    super.initState();
    _cargar();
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
      if (mounted) setState(() => _errorCarga = mensajeErrorAmable(e));
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    // Yunque exhaustivo 1.37 (X5-04, defensa en profundidad): la
    // pantalla tiene puerta de rol PROPIA — un no-dueño ni
    // siquiera carga nombres/montos pactados en memoria (todas
    // sus puertas de llegada ya eran solo-dueño, pero la lista
    // no depende de ellas para no filtrar).
    if (!AuthService().isOwner) {
      if (mounted) {
        setState(() {
          _especiales = [];
          _nombres = {};
          _cargando = false;
        });
      }
      return;
    }
    final precios = await preciosVigentes();
    final especiales = await tarifasActivas();
    final clientes = await LocalDb.instance.allMirror('clientes');
    final nombres = <int, String>{};
    for (final c in clientes) {
      final id = (c['id'] as num?)?.toInt();
      if (id != null) nombres[id] = '${c['nombre'] ?? 'Cliente $id'}';
    }
    if (!mounted) return;
    setState(() {
      _precios = precios;
      _especiales = especiales;
      _nombres = nombres;
      _errorCarga = null;
      _cargando = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // X5-04: puerta de rol propia con el estado compartido de
    // las pantallas hermanas solo-dueño de Administración
    // (candado + «Solo el dueño», cuerpoSoloDuenoAdmin).
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron(context, 'Tarifas'),
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo el dueño',
          subtitulo: 'Las tarifas especiales son solo del dueño.',
        ),
      );
    }
    // F2G-33: la sección «activas» NO incluye vencidas —
    // las vencidas van en su propia sección, nombrada.
    final hoyLista = hoyHabanaIso();
    final vigentesL = _especiales
        .where((e) => estadoRevisionTarifa(e, hoyLista) != 'vencida')
        .toList();
    final vencidasL = _especiales
        .where((e) => estadoRevisionTarifa(e, hoyLista) == 'vencida')
        .toList();
    return Scaffold(
      appBar: appBarIron(context, 'Tarifas'),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando tarifas…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudieron cargar las tarifas',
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
              onRefresh: _cargar,
              child: ListView(
                padding: const EdgeInsets.all(AppEspacio.lg),
                children: [
                  const Text('Precios estándar', style: AppTexto.titulo),
                  const SizedBox(height: 8),
                  // P-GES-02 (1.48): sin literales de reserva —
                  // una tarifa ausente se pinta «Sin configurar»,
                  // nunca como un precio viejo inventado.
                  _filaPrecio('Mensualidad en efectivo',
                      _precios['mensual']),
                  _filaPrecio('Mensualidad por transferencia',
                      _precios['transfer']),
                  _filaPrecio('Mensualidad menores',
                      _precios['menores']),
                  _filaPrecio('Semana', _precios['semanal']),
                  _filaPrecio('Quincena', _precios['quincenal']),
                  _filaPrecio('Pago diario', _precios['diario']),
                  const SizedBox(height: 8),
                  const Text(
                    'La Cuenta a la Casa es precio 0 y va por encima '
                    'de todo. Una tarifa especial vigente gana a '
                    'menores y a la Oferta; un método en vacío cae al '
                    'siguiente escalón, nunca directo al estándar.',
                    style: AppTexto.secundario,
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      const Expanded(
                          child: Text('Tarifas especiales activas',
                              style: AppTexto.titulo)),
                      if (AuthService().isOwner)
                        FilledButton.icon(
                          onPressed: () async {
                            await mostrarModalTarifaEspecial(context);
                            _cargar();
                          },
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Nueva'),
                        ),
                    ],
                  ),
                  // T14 (1.20): aviso de tarifas por revisar.
                  // 1.29 (FB-06 · D-B1-06): el texto distingue la
                  // VERDAD de cada estado — la VENCIDA ya no se
                  // aplica (el motor cobra la tarifa normal,
                  // T14-A); la que está por vencer sí sigue
                  // aplicando. Antes un solo texto decía «sigue
                  // aplicando» de ambas y era falso para las
                  // vencidas.
                  Builder(builder: (_) {
                    final hoy = hoyHabanaIso();
                    final vencidas = _especiales
                        .where((e) =>
                            estadoRevisionTarifa(e, hoy) == 'vencida')
                        .length;
                    final porVencer = _especiales
                        .where((e) =>
                            estadoRevisionTarifa(e, hoy) ==
                            'por_vencer')
                        .length;
                    if (vencidas == 0 && porVencer == 0) {
                      return const SizedBox.shrink();
                    }
                    final frases = <String>[
                      if (vencidas > 0)
                        vencidas == 1
                            ? '1 tarifa vencida: ya no se aplica; se cobra la tarifa normal hasta renovarla.'
                            : '$vencidas tarifas vencidas: ya no se aplican; se cobra la tarifa normal hasta renovarlas.',
                      if (porVencer > 0)
                        porVencer == 1
                            ? '1 vence pronto: sigue aplicando; revísala antes de que caduque.'
                            : '$porVencer vencen pronto: siguen aplicando; revísalas antes de que caduquen.',
                    ];
                    return Padding(
                      padding:
                          const EdgeInsets.only(bottom: AppEspacio.sm),
                      child: Tarjeta(
                        child: Row(
                          children: [
                            Icon(Icons.warning_amber_rounded,
                                // F2G-33: el aviso superior con
                                // la severidad de sus tarjetas —
                                // error si hay vencidas, alerta
                                // si solo vencen pronto.
                                color: vencidas > 0
                                    ? AppColores.error
                                    : AppColores.alerta),
                            const SizedBox(width: AppEspacio.sm),
                            Expanded(
                              child: Text(
                                frases.join(' '),
                                style: AppTexto.cuerpo,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  if (vigentesL.isEmpty)
                    const Text('Ninguna tarifa especial activa.',
                        style: AppTexto.secundario),
                  for (final e in vigentesL) _tarjetaEspecial(e),
                  if (vencidasL.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const Text('Vencidas — ya no se aplican',
                        style: AppTexto.titulo),
                    const SizedBox(height: 8),
                    for (final e in vencidasL) _tarjetaEspecial(e),
                  ],
                ],
              ),
            ),
    );
  }

  /// F2G-33: la tarjeta de una tarifa especial (la pintan
  /// las dos secciones: vigentes y vencidas).
  Widget _tarjetaEspecial(Map<String, dynamic> e) {
    return Card(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      ListTile(
                        leading: Icon(Icons.local_offer_rounded,
                            color: AppColores.textoSecundario(context)),
                        title: Text(_nombres[
                                (e['cliente_id'] as num?)?.toInt()] ??
                            // F2G-33: sin nombre, una sola
                            // presentación útil — no el id crudo.
                            'Cliente sin nombre'),
                        subtitle: Text(
                            '${e['nombre'] ?? ''} · ${e['periodo'] ?? 'mensual'}\n'
                            'Efectivo: ${_montoTexto((e['monto_efectivo'] as num?)?.toDouble())} · '
                            'Transferencia: ${_montoTexto((e['monto_transferencia'] as num?)?.toDouble())}'
                            // F2G-33: el especial se lee JUNTO
                            // al estándar de su periodo, en la
                            // misma fila monetaria.
                            '${(e['periodo'] ?? 'mensual') == 'mensual' ? '\nEstándar: ${_montoTexto(_precios['mensual'])} efectivo · ${_montoTexto(_precios['transfer'])} transferencia' : ''}'
                            '${(e['vigente_hasta'] as String?) != null ? '\nHasta: ${fmtFecha(e['vigente_hasta'])}' : ''}'),
                        isThreeLine: true,
                        onTap: AuthService().isOwner
                            ? () async {
                                // 1.39 (G2-03): el formulario abre
                                // en el periodo de ESTA tarjeta —
                                // antes siempre abría en 'mensual'
                                // y guardar sobrescribía la mensual.
                                await mostrarModalTarifaEspecial(
                                  context,
                                  clienteId:
                                      (e['cliente_id'] as num?)?.toInt(),
                                  clienteNombre: _nombres[
                                      (e['cliente_id'] as num?)?.toInt()],
                                  periodo:
                                      '${e['periodo'] ?? 'mensual'}',
                                );
                                _cargar();
                              }
                            : null,
                      ),
                      Builder(builder: (_) {
                        final est = estadoRevisionTarifa(
                            e, hoyHabanaIso());
                        if (est != 'vencida' && est != 'por_vencer') {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(
                              16, 0, 16, 12),
                          child: ChipEstado.semantico(
                            // 1.29 (FB-06): la vencida dice la
                            // verdad operativa — ya no se aplica.
                            texto: est == 'vencida'
                                ? 'Vencida — ya no se aplica'
                                : 'Vence pronto — por revisar',
                            significado: est == 'vencida'
                                ? SignificadoChip.error
                                : SignificadoChip.alerta,
                          ),
                        );
                      }),
                        ],
                      ),
                    );
  }

  // P-GES-02: monto nullable — null se pinta «Sin configurar».
  Widget _filaPrecio(String etiqueta, double? monto) => Padding(
        padding: const EdgeInsets.only(bottom: AppEspacio.xs),
        child: Row(
          children: [
            Expanded(child: Text(etiqueta, style: AppTexto.cuerpo)),
            // 1.36 (136-300/314): el monto es cifraFila
          Text(monto == null ? 'Sin configurar' : '${fmtMonto(monto)} CUP',
              style: AppTexto.cifraFila),
          ],
        ),
      );

  String _montoTexto(double? m) =>
      m == null ? 'sin especial' : '${fmtMonto(m)} CUP';
}

/// Modal D6: otorgar / editar / revocar una tarifa especial.
///
/// - Con [clienteId]: modo un cliente (desde la ficha). Pre-carga la
///   fila activa del periodo elegido (ambos métodos).
/// - Sin [clienteId]: modo multi (desde TarifasScreen). Primero se
///   eligen los clientes; al guardar, una fila por cliente.
/// 136-479: devuelve si hubo cambio (guardar/revocar).
Future<bool> mostrarModalTarifaEspecial(
  BuildContext context, {
  int? clienteId,
  String? clienteNombre,
  // 1.39 (G2-03): periodo en el que abre el formulario (el de
  // la tarjeta tocada). Sin él, 'mensual' como siempre.
  String periodo = 'mensual',
}) async {
  if (!AuthService().isOwner) return false;
  if (clienteId == null) {
    final ids = await _elegirClientes(context);
    if (ids == null || ids.isEmpty || !context.mounted) return false;
    return _formularioTarifa(context, clienteIds: ids);
  }
  return _formularioTarifa(context,
      clienteIds: [clienteId],
      clienteNombre: clienteNombre,
      periodoInicial: periodo);
}

Future<List<int>?> _elegirClientes(BuildContext context) async {
  // 1.36 H-B3 (136-845): el diálogo se abre AL MOMENTO y
  // carga la lista dentro (con su EstadoCargando) — antes
  // se esperaba la lista antes de abrir y el toque
  // parecía muerto.
  return showDialog<List<int>>(
    context: context,
    builder: (ctx) => const _DialogoElegirClientesTarifa(),
  );
}

/// 1.30 (Oleada 7, clase B): selector de clientes de la
/// tarifa como StatefulWidget propio: posee y dispone el
/// controlador del filtro (antes se creaba en la función y
/// nunca se liberaba). Devuelve los ids elegidos o null.
class _DialogoElegirClientesTarifa extends StatefulWidget {
  const _DialogoElegirClientesTarifa();

  @override
  State<_DialogoElegirClientesTarifa> createState() =>
      _DialogoElegirClientesTarifaState();
}

class _DialogoElegirClientesTarifaState
    extends State<_DialogoElegirClientesTarifa> {
  final _filtro = TextEditingController();
  final _elegidos = <int>{};
  // 1.36 H-B3 (136-845): la lista se carga DENTRO del
  // diálogo ya abierto.
  List<Map<String, dynamic>> _todos = const [];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    () async {
      final todos = await listaClientes('');
      if (!mounted) return;
      setState(() {
        _todos = todos;
        _cargando = false;
      });
    }();
  }

  @override
  void dispose() {
    _filtro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _filtro.text.trim().toLowerCase();
    final visibles = q.isEmpty
        ? _todos
        : _todos
            .where((c) =>
                '${c['nombre'] ?? ''}'.toLowerCase().contains(q))
            .toList();
    return DialogoApp(
      titulo: 'Elegir clientes',
      iconoTitulo: Icons.group_rounded,
      contenido: SizedBox(
        width: double.maxFinite,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _filtro,
              decoration: const InputDecoration(
                  hintText: 'Filtrar por nombre',
                  border: OutlineInputBorder()),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              // 1.36 H-B3 (136-845/839): cargando con el
              // componente de la casa; sin resultados con
              // EstadoVacio; y las filas SIN id van
              // deshabilitadas con su aviso (antes no se
              // podían marcar y nadie decía por qué).
              child: _cargando
                  ? const EstadoCargando(texto: 'Cargando clientes…')
                  : visibles.isEmpty
                      ? const EstadoVacio(
                          icono: Icons.search_off_rounded,
                          titulo: 'Sin resultados para ese nombre.',
                        )
                      : ListView(
                          children: [
                            for (final c in visibles)
                              CheckboxListTile(
                                dense: true,
                                title: Text('${c['nombre'] ?? ''}'),
                                subtitle: (c['id'] as num?)?.toInt() ==
                                        null
                                    ? const Text(
                                        'Sin identificador: no se puede marcar')
                                    : null,
                                value: _elegidos.contains(
                                    (c['id'] as num?)?.toInt()),
                                onChanged: (c['id'] as num?)?.toInt() ==
                                        null
                                    ? null
                                    : (v) => setState(() {
                                          final id = (c['id'] as num?)
                                              ?.toInt();
                                          if (id == null) return;
                                          if (v == true) {
                                            _elegidos.add(id);
                                          } else {
                                            _elegidos.remove(id);
                                          }
                                        }),
                              ),
                          ],
                        ),
            ),
          ],
        ),
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context, null),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed: _elegidos.isEmpty
                ? null
                : () => Navigator.pop(context, _elegidos.toList()),
            child: Text('Continuar (${_elegidos.length})')),
      ],
    );
  }
}

/// Datos que devuelve el formulario de tarifa al guardar.
/// 1.36 H-B1 (136-479): [revocada] marca la salida por
/// revocación — también es un cambio, y el llamador debe
/// recargar solo si hubo cambio de verdad.
typedef _DatosTarifa = ({
  String nombre,
  String efectivo,
  String transfer,
  String desde,
  String hasta,
  String motivo,
  String periodo,
  bool revocada,
});

/// Devuelve true si la tarifa CAMBIÓ (guardada o revocada).
Future<bool> _formularioTarifa(
  BuildContext context, {
  required List<int> clienteIds,
  String? clienteNombre,
  // 1.39 (G2-03): periodo inicial del formulario.
  String periodoInicial = 'mensual',
}) async {
  final esMulti = clienteIds.length > 1;
  // Pre-carga inicial del periodo de apertura (1.39 G2-03:
  // el de la tarjeta tocada, no siempre 'mensual'), ANTES de
  // abrir, como siempre: el diálogo nace ya con los valores
  // de la fila activa de ESE periodo (o vacío si no hay).
  Map<String, dynamic>? activaPrevia;
  if (!esMulti) {
    activaPrevia =
        await tarifaActivaPara(clienteIds.first, periodoInicial);
  }
  if (!context.mounted) return false;

  final datos = await showDialog<_DatosTarifa>(
    context: context,
    builder: (ctx) => _DialogoFormularioTarifa(
      clienteIds: clienteIds,
      clienteNombre: clienteNombre,
      previaInicial: activaPrevia,
      periodoInicial: periodoInicial,
    ),
  );
  if (datos == null || !context.mounted) return false;
  // 136-479: revocar ya cambió la tarifa dentro del
  // diálogo; no hay nada que otorgar.
  if (datos.revocada) return true;
  final periodo = datos.periodo;

  // Validación de respaldo (SL-9 G09-1: la validación VIVE en
  // el diálogo — ver errorValidacionTarifaEspecial — y esta es
  // solo la red de seguridad del llamador: si el diálogo ya
  // validó, aquí nunca debería dispararse).
  final ef = _parseMonto(datos.efectivo);
  final tr = _parseMonto(datos.transfer);
  final error = errorValidacionTarifaEspecial(
    nombre: datos.nombre,
    efectivo: datos.efectivo,
    transfer: datos.transfer,
    desde: datos.desde,
    hasta: datos.hasta,
    motivo: datos.motivo,
  );
  if (error != null) {
    if (!context.mounted) return false;
    mostrarSnack(context, error, significado: SignificadoChip.error);
    return false;
  }

  // Multi: si algún método pasaría de tener valor a null para algún
  // cliente, confirmar listando los afectados (ajuste 1).
  if (esMulti) {
    final afectados = <String>[];
    // 1.49 (A5a-01): las previas de todos los clientes se
    // resuelven en lote una sola vez (misma regla que
    // tarifaActivaPara) en vez de refusionar el universo
    // de tarifas por cliente.
    final previas = await tarifasActivasPorCliente(periodo);
    for (final cid in clienteIds) {
      final prev = previas[cid];
      if (prev == null) continue;
      if (ef == null && prev['monto_efectivo'] != null) {
        afectados.add('Cliente $cid: efectivo quedará sin especial');
      }
      if (tr == null && prev['monto_transferencia'] != null) {
        afectados
            .add('Cliente $cid: transferencia quedará sin especial');
      }
    }
    if (afectados.isNotEmpty && context.mounted) {
      final conf = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Quitar esas especiales?'),
          content: Text(afectados.join('\n')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Sí, guardar así')),
          ],
        ),
      );
      if (conf != true) return false;
    }
  }

  // 1.36 H-B3 (136-840): otorgar va envuelto — si lanza,
  // el dueño recibe el FALLO de una acción de dinero (no
  // silencio) y no se anuncia éxito.
  try {
    await otorgarTarifaEspecialMulti(
      clienteIds: clienteIds,
      nombre: datos.nombre.trim(),
      montoEfectivo: ef,
      montoTransferencia: tr,
      periodo: periodo,
      vigenteDesde: datos.desde.trim(),
      vigenteHasta:
          datos.hasta.trim().isEmpty ? null : datos.hasta.trim(),
      motivo: datos.motivo.trim(),
      otorgadoPor: AuthService().telegramId,
    );
  } catch (e) {
    AppLog.error('tarifas', 'otorgar_fallo', d: '$e');
    if (!context.mounted) return false;
    mostrarSnack(context,
        'No se pudo guardar la tarifa: ${mensajeErrorAmable(e)}',
        significado: SignificadoChip.error);
    return false;
  }
  // Como tras revocar: subir en cuanto se guarda.
  SyncEngine.instance.push();
  if (!context.mounted) return true;
  mostrarSnack(context, 'Tarifa especial guardada', significado: SignificadoChip.exito);
  return true;
}

/// SL-9 (G09-1): validación del formulario de tarifa especial,
/// PURA sobre los textos del diálogo. Vive aquí para que el
/// propio diálogo la ejecute ANTES de cerrarse (antes validaba
/// el llamador tras el pop: el error salía en la pantalla de
/// fondo y el dueño retecleaba todo). Devuelve el mensaje de
/// error o null si los datos valen. Las fechas llegan en ISO
/// (aaaa-mm-dd) desde el CampoFecha de la casa: el mensaje
/// nunca pide un formato de máquina (G09-2).
String? errorValidacionTarifaEspecial({
  required String nombre,
  required String efectivo,
  required String transfer,
  required String desde,
  required String hasta,
  required String motivo,
}) {
  final ef = _parseMonto(efectivo);
  final tr = _parseMonto(transfer);
  if (nombre.trim().isEmpty) {
    return 'Falta el nombre de la tarifa.';
  } else if (_montoIlegible(efectivo)) {
    // 1.39 (G2-04): un monto escrito que no se entiende NO se
    // guarda como «sin especial» en silencio (eso borraba la
    // tarifa buena al editar): es error visible.
    return 'El monto en efectivo no se entiende: escribe el '
        'número (ej. 1.500) o déjalo vacío.';
  } else if (_montoIlegible(transfer)) {
    return 'El monto por transferencia no se entiende: '
        'escribe el número (ej. 1.500) o déjalo vacío.';
  } else if (ef == null && tr == null) {
    return 'Pon al menos un monto (efectivo o transferencia).';
  } else if ((ef != null && ef <= 0) || (tr != null && tr <= 0)) {
    return 'Los montos deben ser mayores que 0.';
  } else if (motivo.trim().isEmpty) {
    return 'Falta el motivo (es obligatorio y queda en el historial).';
  } else if (DateTime.tryParse(desde.trim()) == null) {
    return 'Elige la fecha desde la que rige la tarifa.';
  } else if (hasta.trim().isNotEmpty &&
      DateTime.tryParse(hasta.trim()) == null) {
    return 'La fecha de fin no es válida; elígela de nuevo.';
  } else if (hasta.trim().isNotEmpty &&
      hasta.trim().compareTo(desde.trim()) < 0) {
    return 'Vigente hasta no puede ser antes que vigente desde.';
  }
  return null;
}

/// 1.36 H-B3 (136-839): el CAMPO culpable de la validación
/// ('nombre' | 'montos' | 'motivo' | 'desde' | 'hasta'),
/// con el mismo orden de chequeos que
/// errorValidacionTarifaEspecial — el diálogo pinta el
/// errorText en ese campo en vez de un texto suelto al
/// final del formulario. PURO.
String? campoErrorTarifaEspecial({
  required String nombre,
  required String efectivo,
  required String transfer,
  required String desde,
  required String hasta,
  required String motivo,
}) {
  final ef = _parseMonto(efectivo);
  final tr = _parseMonto(transfer);
  if (nombre.trim().isEmpty) return 'nombre';
  // 1.39 (G2-04): monto ilegible = campo 'montos', como el
  // resto de errores de monto.
  if (_montoIlegible(efectivo) || _montoIlegible(transfer)) {
    return 'montos';
  }
  if (ef == null && tr == null) return 'montos';
  if ((ef != null && ef <= 0) || (tr != null && tr <= 0)) {
    return 'montos';
  }
  if (motivo.trim().isEmpty) return 'motivo';
  if (DateTime.tryParse(desde.trim()) == null) return 'desde';
  if (hasta.trim().isNotEmpty &&
      (DateTime.tryParse(hasta.trim()) == null ||
          hasta.trim().compareTo(desde.trim()) < 0)) {
    return 'hasta';
  }
  return null;
}

/// ISO (aaaa-mm-dd) de una fecha elegida con CampoFecha: el
/// formato que viaja en el payload de la tarifa, sin que el
/// dueño tenga que teclearlo (G09-2).
String _isoFechaTarifa(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

Future<String?> _pedirMotivo(BuildContext context) async {
  return showDialog<String>(
    context: context,
    builder: (ctx) => const _DialogoPedirMotivo(),
  );
}

/// 1.30 (Oleada 7, clase B): diálogo «Motivo de la
/// revocación» como StatefulWidget propio: posee y dispone
/// su controlador (antes se creaba en la función y nunca se
/// liberaba). Devuelve el motivo (vacío = null) o null.
class _DialogoPedirMotivo extends StatefulWidget {
  const _DialogoPedirMotivo();

  @override
  State<_DialogoPedirMotivo> createState() =>
      _DialogoPedirMotivoState();
}

class _DialogoPedirMotivoState extends State<_DialogoPedirMotivo> {
  final _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Motivo de la revocación',
      iconoTitulo: Icons.cancel_rounded,
      contenido: TextField(
          controller: _ctrl,
          autofocus: true,
          decoration: InputDecoration(
              hintText: 'Ej: terminó el pacto',
              border: const OutlineInputBorder(),
              // 1.36 H-B1 (136-321): el motivo vacío ya
              // no cierra en silencio como si se hubiera
              // cancelado — el error se pinta DENTRO.
              errorText: _error),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          }),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context, null),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed: () {
              final t = _ctrl.text.trim();
              if (t.isEmpty) {
                setState(() =>
                    _error = 'El motivo es obligatorio.');
                return;
              }
              Navigator.pop(context, t);
            },
            child: const Text('Revocar')),
      ],
    );
  }
}

/// 1.30 (Oleada 7, clase B): el formulario de tarifa especial
/// como StatefulWidget propio: posee y dispone sus seis
/// controladores (antes se creaban en la función y nunca se
/// liberaban). La pre-carga inicial llega por [previaInicial]
/// (el llamador la espera ANTES de abrir, como siempre); al
/// cambiar el periodo, el propio estado recarga la previa de
/// ese periodo. Devuelve los datos al guardar o null si se
/// cancela o se revoca.
class _DialogoFormularioTarifa extends StatefulWidget {
  final List<int> clienteIds;
  final String? clienteNombre;
  final Map<String, dynamic>? previaInicial;
  // 1.39 (G2-03): periodo en el que abre el formulario.
  final String periodoInicial;
  const _DialogoFormularioTarifa({
    required this.clienteIds,
    required this.clienteNombre,
    required this.previaInicial,
    this.periodoInicial = 'mensual',
  });

  @override
  State<_DialogoFormularioTarifa> createState() =>
      _DialogoFormularioTarifaState();
}

class _DialogoFormularioTarifaState
    extends State<_DialogoFormularioTarifa> {
  final _nombreCtrl = TextEditingController();
  final _efectivoCtrl = TextEditingController();
  final _transferCtrl = TextEditingController();
  final _motivoCtrl = TextEditingController();
  // SL-9 (G09-2): las vigencias son FECHAS elegidas con el
  // CampoFecha de la casa, no texto tecleado con formato.
  DateTime? _desde;
  DateTime? _hasta;
  // SL-9 (G09-1): el error de validación se pinta DENTRO del
  // diálogo y el diálogo no se cierra hasta que valga.
  String? _error;
  // 1.36 H-B3 (136-839): el campo culpable, para su
  // errorText.
  String? _campoError;
  // 1.36 H-B3 (136-845): mientras la previa del periodo
  // carga, los campos no se tocan (la previa sobrescribe).
  bool _cargandoPrevia = false;
  // 1.39 (G2-05): la carga de la previa falló — los valores en
  // pantalla pueden ser del periodo anterior: Guardar y
  // Revocar quedan bloqueados hasta una carga buena.
  bool _errorCargaPrevia = false;
  // 1.39 (G2-05): guarda anti-doble-toque de Revocar.
  bool _revocando = false;
  var _periodo = 'mensual';
  Map<String, dynamic>? _activaPrevia;

  bool get _esMulti => widget.clienteIds.length > 1;

  /// 1.39 (G2-05): las acciones de dinero del diálogo están
  /// bloqueadas mientras la previa carga, si su carga falló o
  /// mientras una revocación está en curso.
  bool get _accionesBloqueadas =>
      _cargandoPrevia || _errorCargaPrevia || _revocando;

  @override
  void initState() {
    super.initState();
    // 1.39 (G2-03): el formulario abre en el periodo pedido
    // (el de la tarjeta tocada), no siempre en 'mensual'.
    _periodo = widget.periodoInicial;
    _desde = DateTime.tryParse(hoyHabanaIso());
    _aplicarPrevia(widget.previaInicial);
  }

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _efectivoCtrl.dispose();
    _transferCtrl.dispose();
    _motivoCtrl.dispose();
    super.dispose();
  }

  void _aplicarPrevia(Map<String, dynamic>? previa) {
    _activaPrevia = previa;
    _error = null;
    _campoError = null;
    // Una previa aplicada es una carga buena: se levanta el
    // bloqueo por error de carga (G2-05).
    _errorCargaPrevia = false;
    if (previa != null) {
      _nombreCtrl.text = '${previa['nombre'] ?? ''}';
      final ef = (previa['monto_efectivo'] as num?)?.toDouble();
      final tr = (previa['monto_transferencia'] as num?)?.toDouble();
      _efectivoCtrl.text = ef == null ? '' : _num(ef);
      _transferCtrl.text = tr == null ? '' : _num(tr);
      _desde = DateTime.tryParse('${previa['vigente_desde'] ?? ''}') ??
          DateTime.tryParse(hoyHabanaIso());
      _hasta = DateTime.tryParse('${previa['vigente_hasta'] ?? ''}');
      _motivoCtrl.text = '${previa['motivo'] ?? ''}';
    } else {
      // Corrección panel 1.10 (BAJO): sin previa, el formulario
      // es «Nueva tarifa» y NO debe conservar los valores del
      // periodo anterior (antes se guardaban como si fueran de
      // este periodo).
      _nombreCtrl.clear();
      _efectivoCtrl.clear();
      _transferCtrl.clear();
      _desde = DateTime.tryParse(hoyHabanaIso());
      _hasta = null;
      _motivoCtrl.clear();
    }
  }

  Future<void> _cargarPrevia() async {
    // Solo en modo un cliente: pre-carga AMBOS métodos de la fila
    // activa de ese periodo (ajuste 1).
    if (_esMulti) return;
    // 1.36 H-B3 (136-845): durante la carga los campos
    // quedan INERTES (IgnorePointer en el build): la
    // previa no pisa a ciegas lo que se esté tecleando.
    setState(() => _cargandoPrevia = true);
    try {
      final previa =
          await tarifaActivaPara(widget.clienteIds.first, _periodo);
      if (!mounted) return;
      setState(() => _aplicarPrevia(previa));
    } catch (e) {
      // 1.39 (G2-05): antes este catch no existía y un fallo
      // dejaba los valores del periodo ANTERIOR en pantalla,
      // listos para guardar/revocar sobre el periodo nuevo.
      // Ahora el fallo se anuncia y las acciones quedan
      // bloqueadas (ver _accionesBloqueadas) hasta que un
      // cambio de periodo cargue bien.
      AppLog.error('tarifas', 'cargar_previa_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _errorCargaPrevia = true;
        _error = 'No se pudo cargar la tarifa de este periodo. '
            'Cambia el periodo para reintentar; mientras tanto '
            'no se puede guardar ni revocar.';
        _campoError = null;
      });
    } finally {
      if (mounted) setState(() => _cargandoPrevia = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: _activaPrevia != null
          ? 'Editar tarifa especial'
          : 'Nueva tarifa especial',
      iconoTitulo: Icons.local_offer_rounded,
      contenido: IgnorePointer(
        // 1.36 H-B3 (136-845): campos inertes mientras la
        // previa del periodo carga.
          ignoring: _cargandoPrevia,
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_cargandoPrevia) ...[
              const EstadoCargando(
                  texto: 'Cargando la tarifa de este periodo…'),
              const SizedBox(height: 8),
            ],
            if (_esMulti)
              const Text(
                'Se creará UNA fila por cliente. Lo que dejes vacío '
                'quedará sin especial para ese método en todos los '
                'clientes elegidos.',
                style: AppTexto.secundario,
              ),
            if (!_esMulti && widget.clienteNombre != null)
              Text('Cliente: ${widget.clienteNombre}',
                  style: AppTexto.cuerpo),
            const SizedBox(height: 8),
            // N1 (estéticas 1.19): campos del sistema.
            // 1.36 H-B3 (136-839): el error va POR CAMPO
            // (errorText), no solo como texto al final.
            CampoTexto(
                controller: _nombreCtrl,
                etiqueta: 'Nombre (ej: Kevin 1000)',
                errorText: _campoError == 'nombre' ? _error : null),
            const SizedBox(height: 8),
            CampoTexto(
                controller: _efectivoCtrl,
                teclado: TextInputType.number,
                etiqueta:
                    'Monto en efectivo (vacío = sin especial)',
                errorText: _campoError == 'montos' ? _error : null),
            const SizedBox(height: 8),
            CampoTexto(
                controller: _transferCtrl,
                teclado: TextInputType.number,
                etiqueta:
                    'Monto por transferencia (vacío = sin especial)',
                errorText: _campoError == 'montos' ? _error : null),
            const SizedBox(height: 8),
            SelectorIronForm<String>(
              valorInicial: _periodo,
              etiqueta: 'Periodo',
              opciones: const [
                OpcionSelector('mensual', 'Mensual'),
                OpcionSelector('semanal', 'Semanal'),
                OpcionSelector('quincenal', 'Quincenal'),
              ],
              alCambiar: (v) async {
                if (v == null) return;
                setState(() => _periodo = v);
                await _cargarPrevia();
              },
            ),
            const SizedBox(height: 8),
            // SL-9 (G09-2): selector de fecha de la casa; el
            // formato ISO viaja por dentro, nunca se teclea.
            CampoFecha(
              valor: _desde,
              etiqueta: 'Vigente desde',
              limpiable: false,
              onCambio: (f) => setState(() {
                _desde = f;
                _error = null;
              }),
            ),
            const SizedBox(height: 8),
            CampoFecha(
              valor: _hasta,
              etiqueta: 'Vigente hasta (sin fecha = sin fin)',
              onCambio: (f) => setState(() {
                _hasta = f;
                _error = null;
              }),
            ),
            const SizedBox(height: 8),
            CampoTexto(
                controller: _motivoCtrl,
                etiqueta: 'Motivo (obligatorio, interno: '
                    'nunca sale en mensajes)',
                errorText: _campoError == 'motivo' ? _error : null),
            // SL-9 (G09-1): el error de validación DENTRO del
            // diálogo, junto a los campos, sin cerrar nada.
            // (136-839: además va por campo vía errorText;
            // este texto queda para los errores de FECHA,
            // que no tienen campo de texto.)
            if (_error != null &&
                (_campoError == 'desde' || _campoError == 'hasta' ||
                    _campoError == null)) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: AppTexto.cuerpo
                      .copyWith(color: AppColores.error)),
            ],
          ],
          ),
        ),
      acciones: [
        if (_activaPrevia != null && !_esMulti)
          TextButton(
              // 1.39 (G2-05): Revocar nace bloqueado mientras la
              // previa carga, si su carga falló o si ya hay una
              // revocación en curso.
              onPressed: _accionesBloqueadas
                  ? null
                  : () async {
                      // 1.39 (G2-05): guarda anti-doble-toque y
                      // try/catch — antes un doble toque revocaba
                      // dos veces y un fallo lanzaba sin aviso.
                      if (_revocando) return;
                      setState(() => _revocando = true);
                      try {
                        final motivo = await _pedirMotivo(context);
                        if (motivo == null || !mounted) return;
                        await revocarTarifaEspecial(
                            id: '${_activaPrevia!['id']}',
                            motivo: motivo);
                        // Corrección panel 1.10: subir la revocación en
                        // cuanto se confirma, no esperar al próximo push
                        // (antes la ventana en que el espejo viejo
                        // volvía a mostrarla activa duraba un turno).
                        SyncEngine.instance.push();
                        // Cerrar SIN guardar: el registro sale con
                        // revocada=true (136-479) — el código de
                        // arriba lo lee como «hubo cambio» y no
                        // otorga nada nuevo. 1.39 (G2-03): el
                        // periodo devuelto es el del formulario,
                        // no un 'mensual' fijo.
                        if (context.mounted) {
                          Navigator.pop(context, (
                            nombre: '',
                            efectivo: '',
                            transfer: '',
                            desde: '',
                            hasta: '',
                            motivo: '',
                            periodo: _periodo,
                            revocada: true,
                          ));
                        }
                      } catch (e) {
                        AppLog.error('tarifas', 'revocar_fallo',
                            d: '$e');
                        if (mounted) {
                          mostrarSnack(context,
                              'No se pudo revocar la tarifa: '
                              '${mensajeErrorAmable(e)}',
                              significado: SignificadoChip.error);
                        }
                      } finally {
                        if (mounted) {
                          setState(() => _revocando = false);
                        }
                      }
                    },
              child: const Text('Revocar',
                  style: TextStyle(color: AppColores.error))),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        FilledButton(
            // 1.39 (G2-05): Guardar bloqueado mientras la previa
            // del periodo carga, si su carga falló o si hay una
            // revocación en curso (antes se podía guardar con
            // los valores del periodo anterior).
            onPressed: _accionesBloqueadas
                ? null
                : () {
              // SL-9 (G09-1): validar ANTES de cerrar; si algo
              // falla, el error se pinta dentro y lo tecleado
              // se conserva (antes el pop salía primero y el
              // aviso caía en la pantalla de fondo).
              final datos = (
                nombre: _nombreCtrl.text,
                efectivo: _efectivoCtrl.text,
                transfer: _transferCtrl.text,
                desde: _desde == null ? '' : _isoFechaTarifa(_desde!),
                hasta: _hasta == null ? '' : _isoFechaTarifa(_hasta!),
                motivo: _motivoCtrl.text,
                periodo: _periodo,
                revocada: false,
              );
              final error = errorValidacionTarifaEspecial(
                nombre: datos.nombre,
                efectivo: datos.efectivo,
                transfer: datos.transfer,
                desde: datos.desde,
                hasta: datos.hasta,
                motivo: datos.motivo,
              );
              if (error != null) {
                setState(() {
                  _error = error;
                  // 1.36 H-B3 (136-839): el campo culpable.
                  _campoError = campoErrorTarifaEspecial(
                    nombre: datos.nombre,
                    efectivo: datos.efectivo,
                    transfer: datos.transfer,
                    desde: datos.desde,
                    hasta: datos.hasta,
                    motivo: datos.motivo,
                  );
                });
                return;
              }
              Navigator.pop(context, datos);
            },
            child: const Text('Guardar')),
      ],
    );
  }
}

double? _parseMonto(String raw) {
  if (raw.trim().isEmpty) return null;
  // 1.39 (G2-04): el parseo es el de la casa
  // (parseMontoEditable, negocio.dart): el punto agrupa
  // MILES y la coma es el decimal — «1.500» vale 1500, no
  // 1,5 CUP como salía del reemplazo ciego de comas por
  // puntos. Vacío = «sin especial» (legítimo); un texto no
  // vacío que no parsea devuelve null aquí, pero la
  // validación lo distingue y lo avisa (ver
  // errorValidacionTarifaEspecial): nunca se guarda como
  // «sin especial» en silencio.
  // Autoauditoría 1.22 #2 (clase N-2): un monto no finito no
  // es un monto (parseMontoEditable ya lo exige).
  return parseMontoEditable(raw);
}

/// 1.39 (G2-04): ¿el texto de un monto trae algo escrito que
/// no se puede interpretar? Vacío no es ilegible: es «sin
/// especial», una decisión legítima del dueño.
bool _montoIlegible(String raw) =>
    raw.trim().isNotEmpty && _parseMonto(raw) == null;

// F2G-04 (132-20): la precarga escribe con el formato de la casa
// (fmtMonto), que _parseMonto/parseMontoEditable lee de vuelta.
String _num(double v) => fmtMonto(v);
