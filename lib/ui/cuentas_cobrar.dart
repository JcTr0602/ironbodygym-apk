/// 💸 Vencidos por cobrar: clientes vencidos agrupados por
/// antigüedad (y por monto dentro de cada grupo). El dinero
/// dormido, visible. (F2F-25, 114-21: el doc decía «por monto»
/// y la vista agrupa por antigüedad — ahora dicen lo mismo.)
library;

import 'package:flutter/material.dart';

import '../cliente_protegido.dart';
import '../negocio.dart';
import '../precio_cobro.dart';
import '../tarifa_especial.dart';
import 'app_bar.dart';
import 'buscar.dart';
import 'componentes.dart';
import 'skeleton.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'widgets.dart';
import '../app_log.dart';

class CuentasCobrarScreen extends StatefulWidget {
  /// 1.25 T74: dentro de «Por cobrar» va sin Scaffold
  /// propio y sin su héroe (el combinado lo pone la
  /// pantalla única); reporta su total con [onTotalCup].
  final bool incrustada;
  final ValueChanged<double>? onTotalCup;

  /// 1.39 G-A-20 (gemelo del de fiados, ARGON-137 B5):
  /// la carga terminó en fallo (true) o en éxito (false)
  /// — el héroe combinado de «Por cobrar» se entera y
  /// deja de enseñar la cifra anterior como si fuera buena.
  final ValueChanged<bool>? onFalloCarga;

  /// 1.48 (F3B-35): controlador de la lista, para que el
  /// héroe de «Por cobrar» pueda llevarla a su inicio al
  /// tocar la cubeta de Vencidos. Null = la lista manda
  /// con su controlador implícito, como siempre.
  final ScrollController? controladorLista;

  const CuentasCobrarScreen(
      {super.key,
      this.incrustada = false,
      this.onTotalCup,
      this.onFalloCarga,
      this.controladorLista});

  @override
  State<CuentasCobrarScreen> createState() =>
      _CuentasCobrarScreenState();
}

class _CuentasCobrarScreenState
    extends State<CuentasCobrarScreen> {
  bool _cargando = true;
  // 1.39 G-A-20: la última carga falló — el build pinta
  // el error con reintento, nunca el vacío sano.
  bool _falloCarga = false;
  List<Map<String, dynamic>> _cuentas = [];
  double _total = 0;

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
      // 1.39 G-A-20: éxito — la bandera baja y el
      // padre (héroe combinado) se entera.
      if (mounted) setState(() => _falloCarga = false);
      widget.onFalloCarga?.call(false);
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // 1.39 G-A-20: y se VE — antes el fallo se pintaba
      // como «Sin vencidos por cobrar · Todos los
      // clientes activos están al día» con total 0.
      if (mounted) setState(() => _falloCarga = true);
      widget.onFalloCarga?.call(true);
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    setState(() => _cargando = true);
    // Yunque B (YB-CLI-08): la hora de pared ya no se usa
    // aquí — el atraso sale de diasRestantes (días UTC).
    final todos = <Map<String, dynamic>>[
      ...await atrasados(masDe30: false),
      ...await atrasados(masDe30: true),
    ]
        // P2#5: los protegidos no aparecen para un no-dueño.
        .where((c) => !esVistaProtegida(c))
        .toList();
    final res = <Map<String, dynamic>>[];
    double total = 0;
    // v1.3.2 (Argón #16): tarifa vigente una sola vez (fuera del loop).
    final pr = await preciosVigentes();
    // 1.49 (A5a-01): las especiales del mes se resuelven EN
    // LOTE una sola vez (tarifasActivasPorCliente, la misma
    // regla de tarifaActivaPara) — antes cada precio del
    // bucle refusionaba todo el universo de tarifas vía
    // precioCobroParaCliente.
    final especialesMes = await tarifasActivasPorCliente('mensual');
    for (final c in todos) {
      final ph = '${c['pagado_hasta'] ?? ''}';
      int dias = 0;
      // 1.50 (A6c-33): la fecha se marca VÁLIDA solo si el
      // cálculo canónico la parsea — una no parseable ya no
      // cae en dias=0 (banda «De 1 a 30 días») sino en la de
      // sin fecha.
      var fechaValida = false;
      if (ph.length >= 10) {
        // Yunque B (YB-CLI-08): el atraso sale del cálculo
        // canónico (días en UTC): antes se restaba
        // ahoraHabana() CON hora contra una medianoche local
        // — instante contra día — y el conteo heredaba el
        // sesgo del cambio de hora.
        final dr = diasRestantes(ph);
        if (dr != null) {
          fechaValida = true;
          if (dr < 0) dias = -dr;
        }
      }
      // P2#5: el precio respeta tarifas especiales
      // (el esMenor?menores:mensual viejo las ignoraba). Casa ya
      // queda fuera en atrasados(); si aun así llegara, su precio
      // es 0 y no infla el total.
      final precio = precioCobroConEspecial(
        cliente: c,
        periodo: 'mensual',
        metodo: 'efectivo',
        precios: pr,
        especial:
            especialesMes[(c['id'] as num?)?.toInt() ?? 0],
      );
      final monto = precio.monto;
      total += monto;
      res.add({
        'cliente_id': (c['id'] as num?)?.toInt(),
        'nombre': '${c['nombre'] ?? '—'}',
        'dias': dias,
        'fecha_valida': fechaValida,
        'monto': monto,
        'pagado_hasta': ph.length >= 10
            ? ph.substring(0, 10)
            : ph,
        'foto_storage': c['foto_storage'] as String?,
      });
    }
    // Mayor monto primero: el dinero más gordo arriba.
    res.sort((a, b) =>
        (b['monto'] as double).compareTo(a['monto'] as double));
    if (mounted) {
      setState(() {
        _cuentas = res;
        _total = total;
        _cargando = false;
      });
      widget.onTotalCup?.call(total);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 1.36 H-C3 (136-1035, GF-071): esqueleto de la casa
    // también en las cuentas de mensualidades vencidas.
    final cuerpo = _cargando
          ? const Padding(
              padding: EdgeInsets.all(AppEspacio.lg),
              child: SkeletonLista(items: 3))
          // 1.39 G-A-20: con la carga fallida se pinta el
          // error con reintento (también incrustada: el
          // vacío «Sin vencidos por cobrar» sería mentir;
          // el héroe del padre además lo dice vía
          // onFalloCarga).
          : _falloCarga
              ? EstadoError(
                  titulo: 'No se pudieron cargar los vencidos',
                  onReintentar: _cargar,
                )
              : RefrescoIron(
              onRefresh: _cargar,
              child: ListView(
                controller: widget.controladorLista,
                padding:
                    const EdgeInsets.all(AppEspacio.lg),
                children: [
                  if (!widget.incrustada) ...[
                    const SyncBanner(alcance: 'pagos'),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  // Hero: tarjeta carbón con el total
                  // (texto claro legible en ambos temas).
                  // 1.25 T74: incrustada no lo pinta — el
                  // total combinado es el héroe de la
                  // pantalla única.
                  // F2F-25 (114-20): sin vencidos NO hay héroe en
                  // cero duplicando el EstadoVacio de abajo.
                  if (!widget.incrustada && _cuentas.isNotEmpty)
                  Tarjeta(
                    color: AppColores.carbon,
                    child: Column(
                      children: [
                        Text(
                          'Dinero dormido en vencidos',
                          style: AppTexto.secundario.copyWith(
                              color: Colors.white70),
                        ),
                        Text(
                          '${fmtMonto(_total)} CUP',
                          style: AppTexto.display.copyWith(
                              color: AppColores.naranja),
                        ),
                        Text(
                          '${_cuentas.length} clientes vencidos',
                          style: AppTexto.minuscula.copyWith(
                              color: Colors.white70),
                        ),
                        // 1.25 T28: la regla, dicha: cada
                        // monto es UNA mensualidad (la tarifa
                        // del cliente), no su deuda acumulada
                        // — uno de hace 60 días no «debe» el
                        // doble en esta pantalla.
                        Text(
                          'Una mensualidad por cliente '
                          '(su tarifa), no la deuda acumulada',
                          textAlign: TextAlign.center,
                          // F2F-25 (114-20): la aclaración clave va
                          // legible (secundario sobre carbón), no en
                          // la minúscula más débil.
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.textoSobreOscuro),
                        ),
                        // P-GES-04 (B11-P42): el total también
                        // lleva su método: es la suma de las
                        // tarifas de referencia en efectivo.
                        Text(
                          'Total en referencia de efectivo',
                          textAlign: TextAlign.center,
                          style: AppTexto.minuscula.copyWith(
                              color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                  // F2F-25 (114-24): sin héroe no queda su hueco.
                  if (!widget.incrustada && _cuentas.isNotEmpty)
                    const SizedBox(height: AppEspacio.md),
                  if (_cuentas.isEmpty)
                    const EstadoVacio(
                      icono: Icons.check_circle_rounded,
                      titulo: 'Sin vencidos por cobrar',
                      subtitulo:
                          'Todos los clientes activos están al día.',
                    )
                  else
                    // 1.25 T28: agrupado por antigüedad con
                    // subtotal por grupo (antes una sola
                    // lista por monto: el de 5 días y el de
                    // 60 se veían iguales).
                    for (final grupo in _gruposAntiguedad()) ...[
                      Padding(
                        padding: const EdgeInsets.only(
                            top: AppEspacio.sm,
                            bottom: AppEspacio.xs),
                        child: Row(
                          mainAxisAlignment:
                              MainAxisAlignment.spaceBetween,
                          children: [
                            // F2F-25 (114-21): la cabecera del grupo
                            // cuenta sus clientes.
                            Text('${grupo.$1} (${grupo.$2.length})',
                                style: AppTexto.subtitulo),
                            Text(
                              '${fmtMonto(grupo.$3)} CUP',
                              style:
                                  AppTexto.secundario.copyWith(
                                      fontWeight:
                                          FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                      for (final c in grupo.$2)
                      Padding(
                        padding: const EdgeInsets.only(
                            bottom: AppEspacio.sm),
                        child: Tarjeta(
                          padding: EdgeInsets.zero,
                          // 1.29 (D-13): la fila es LA fila única
                          // de la casa (FilaCliente), como en
                          // Buscar y Listas — foto, nombre,
                          // insignia con palabra, barra de
                          // antigüedad y el importe tabular con
                          // su palabra. Antes esta pantalla
                          // componía la suya con ListTile y un
                          // avatar propio con los días dentro.
                          child: FilaCliente(
                            cliente: {
                              'id': c['cliente_id'],
                              'nombre': c['nombre'],
                              'pagado_hasta':
                                  (c['pagado_hasta'] as String)
                                          .isEmpty
                                      ? null
                                      : c['pagado_hasta'],
                              'foto_storage': c['foto_storage'],
                            },
                            diasAtraso: (c['dias'] as int) > 0
                                ? c['dias'] as int
                                : null,
                            importeTexto:
                                '${fmtMonto(c['monto'])} CUP',
                            // P-GES-04 (B11-P42): el importe es
                            // la tarifa de referencia EN EFECTIVO
                            // y la fila lo DICE — antes se
                            // proyectaba todo a la tarifa de
                            // efectivo (4.000) en silencio y un
                            // cliente de transferencia (5.000)
                            // se mezclaba sin que se viera.
                            importeEtiqueta:
                                'tarifa mensual · ref. efectivo',
                            // P2#5: tocar abre la ficha (desde
                            // donde se cobra).
                            onTap: () {
                              final cid = c['cliente_id'] as int?;
                              if (cid == null || cid == 0) return;
                              Navigator.of(context).push(
                                  RutaIron(
                                      builder: (_) => FichaScreen(
                                          clienteId: cid)));
                            },
                          ),
                        ),
                      ),
                    ],
                ],
              ),
            );
    // 1.25 T74: incrustada, el cuerpo va pelado dentro de
    // la pestaña de «Por cobrar».
    if (widget.incrustada) return cuerpo;
    return Scaffold(
      appBar: appBarIron(
        'Vencidos por cobrar',
        acciones: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _cargar,
          ),
        ],
      ),
      body: cuerpo,
    );
  }

  /// 1.25 T28: grupos por antigüedad del vencimiento, con
  /// subtotal (cada monto sigue siendo UNA mensualidad).
  /// Dentro de cada grupo se conserva el orden por monto
  /// descendente de _cargar.
  // 1.49 (A6c-06): los grupos se memoizan por identidad
  // de las cuentas (antes 3 where + 3 fold por build).
  List<Map<String, dynamic>>? _cuentasMemoGrupos;
  List<(String, List<Map<String, dynamic>>, double)>? _gruposMemo;

  List<(String, List<Map<String, dynamic>>, double)>
      _gruposAntiguedad() {
    if (identical(_cuentasMemoGrupos, _cuentas) &&
        _gruposMemo != null) {
      return _gruposMemo!;
    }
    final res = _gruposAntiguedadCalculados();
    _cuentasMemoGrupos = _cuentas;
    _gruposMemo = res;
    return res;
  }

  List<(String, List<Map<String, dynamic>>, double)>
      _gruposAntiguedadCalculados() {
    // 1.50 (A6c-33): «sin fecha» = vacía O no parseable
    // (fecha_valida false): la corrupta no se disfraza de
    // atraso reciente.
    bool sinFecha(Map<String, dynamic> c) =>
        (c['pagado_hasta'] as String).isEmpty ||
        c['fecha_valida'] != true;
    final bandas =
        <(String, bool Function(Map<String, dynamic>))>[
      (
        'De 1 a 30 días',
        (c) => !sinFecha(c) && (c['dias'] as int) <= 30
      ),
      (
        'Más de 30 días',
        (c) => !sinFecha(c) && (c['dias'] as int) > 30
      ),
      ('Sin fecha de vencimiento', sinFecha),
    ];
    final res = <(String, List<Map<String, dynamic>>, double)>[];
    for (final (titulo, test) in bandas) {
      final filas = _cuentas.where(test).toList();
      if (filas.isEmpty) continue;
      final subtotal = filas.fold<double>(
          0, (s, c) => s + ((c['monto'] as num?)?.toDouble() ?? 0));
      res.add((titulo, filas, subtotal));
    }
    return res;
  }
}
