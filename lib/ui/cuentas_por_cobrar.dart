/// Fiados por cobrar — fiados de suplementos pendientes (v1.3.7, Fase B §6.2).
///
/// Lista las ventas con `es_fiado=1` del espejo, con total por cobrar.
/// Al cobrar un fiado se encola la op `saldar_fiado_suplemento` (el
/// servidor lo marca como saldado; el pull lo saca de la lista).
/// Regla de negocio: el fiado NO suma al "Total cobrado" de actividad
/// hasta que se salda.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../auth.dart';
import '../clientes_cli.dart';
import '../cliente_protegido.dart';
import '../errores_sync.dart' show mensajeErrorAmable;
import '../localdb.dart';
import '../negocio.dart'
    show
        esFiadoPendienteVenta,
        fmtFecha,
        fmtMonto,
        totalVentaRegistrado;

export '../negocio.dart' show esFiadoPendienteVenta;
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'skeleton.dart';
import 'diseno.dart';
import 'widgets.dart';
import '../app_log.dart';

/// Totales de fiados separados por moneda (Argón #9, ALTO). El _total()
/// viejo sumaba cant*precio mezclando CUP con USD y la pantalla
/// etiquetaba todo como USD (un fiado de 3000 CUP se mostraba como
/// 3000.00 USD). La moneda ausente es CUP, igual que en
/// HistorialVentasScreen._totales(). PURO.
/// Yunque R5-M4-1: predicado de fiado pendiente con la forma
/// TOLERANTE canónica (un flag vale si es 1 o true). La copia
/// local de la pantalla usaba el cast numérico estricto: una
/// venta cuyo `es_fiado` llegara como bool true quedaba FUERA
/// de «Por cobrar» mientras negocio la contaba como fiado —
/// la deuda desaparecía de la superficie de cobro.
/// Yunque 2.34 (E-1): la definición vive AHORA en
/// negocio.dart (`esFiadoPendienteVenta`) y esta pantalla la
/// re-exporta para sus importadores históricos.

({double cup, double usd}) totalesFiados(
    List<Map<String, dynamic>> fiados) {
  var cup = 0.0;
  var usd = 0.0;
  for (final v in fiados) {
    // Yunque 1.34 (C4-3): el total REGISTRADO manda
    // (totalVentaRegistrado), no cantidad×precio.
    final total = totalVentaRegistrado(v);
    // D2-09: moneda normalizada (LocalDb.monedaDe) — 'usd' en
    // minúsculas antes caía en el cubo CUP.
    if (LocalDb.monedaDe(v) == 'USD') {
      usd += total;
    } else {
      cup += total;
    }
  }
  return (cup: cup, usd: usd);
}

/// Yunque 1.36 exhaustivo (ED-01, ALTA): qué fiados puede VER
/// quien mira, filtrado en la SELECCIÓN del dato (no en el
/// widget). El dueño lo ve todo. Un no-dueño solo ve los fiados
/// que él registró y NUNCA los de un cliente protegido (la
/// regla del registro: del protegido, solo foto y nombre — ni
/// su deuda, ni su importe, ni el botón de cobrarla). Sin
/// telegramId no se puede atribuir la venta: fail-closed,
/// ninguno (antes esa rama enseñaba TODOS los fiados). Un
/// cliente ausente del espejo tampoco se enseña a un no-dueño
/// (mismo fail-closed que la bandeja de WhatsApp). PURO.
List<Map<String, dynamic>> fiadosVisiblesPara(
  List<Map<String, dynamic>> fiados,
  Map<int, Map<String, dynamic>> clientesPorId, {
  required bool esDueno,
  required int? telegramId,
}) {
  if (esDueno) return fiados;
  if (telegramId == null) return const [];
  return fiados.where((v) {
    if ((v['registrado_por'] as num?)?.toInt() != telegramId) {
      return false;
    }
    final cliId = (v['fiado_cliente_id'] as num?)?.toInt() ??
        (v['cliente_id'] as num?)?.toInt();
    final cli = cliId == null ? null : clientesPorId[cliId];
    if (cli == null) return false;
    return !clienteEstaProtegido(cli);
  }).toList();
}

class CuentasPorCobrarScreen extends StatefulWidget {
  /// 1.25 T74: dentro de «Por cobrar» va sin Scaffold
  /// propio ni su tarjeta de total (el héroe combinado
  /// lo pone la pantalla única); reporta sus totales
  /// con [onTotales].
  final bool incrustada;
  final ValueChanged<({double cup, double usd})>? onTotales;

  /// 1.37 (137-10, ADJ-09 F1R-cuentas-D1/D2): la carga
  /// falló — el héroe combinado se entera y deja de enseñar
  /// la cifra anterior (o el «…» eterno) como si fuera buena.
  final VoidCallback? onFalloCarga;

  /// 1.48 (F3B-35): controlador de la lista, para que el
  /// héroe de «Por cobrar» pueda llevarla a su inicio al
  /// tocar la cubeta de Fiados. Null = la lista manda con
  /// su controlador implícito, como siempre.
  final ScrollController? controladorLista;

  const CuentasPorCobrarScreen(
      {super.key,
      this.incrustada = false,
      this.onTotales,
      this.onFalloCarga,
      this.controladorLista});

  @override
  State<CuentasPorCobrarScreen> createState() =>
      _CuentasPorCobrarScreenState();
}

/// 1.15 V2: payload de la op `saldar_fiado_suplemento`.
/// El método viaja explícito (el servidor ya lo lee como
/// `p.metodo or row.metodo or "efectivo"`); el monto y la moneda
/// viajan para que el pendiente CUP de la app pueda valorar la
/// op encolada sin leer el espejo (montoEfectivoOp es síncrona).
Map<String, dynamic> payloadSaldarFiado({
  required dynamic ventaId,
  required String fecha,
  required String metodo,
  required double monto,
  required String moneda,
}) =>
    {
      'venta_id': ventaId,
      'fecha': fecha,
      'metodo': metodo,
      'monto': monto,
      'moneda': moneda,
    };

/// Autoauditoría 1.22 #2 (D2-03): salda un fiado de forma
/// atómica y sin duplicar. Dentro de UNA transacción:
/// (1) re-verifica que NO exista ya una op viva
/// `saldar_fiado_suplemento` para la misma venta (la lista
/// filtra al cargar, pero entre la carga y el toque el espejo
/// pudo refrescarse o perderse la marca optimista: un doble
/// toque encolaba DOS cobros del mismo fiado y el segundo se
/// aplicaba contra una venta ya saldada); (2) encola la op;
/// (3) marca el espejo. Devuelve false si ya había un cobro
/// pendiente (nada escrito).
/// P-GES-05 (1.48): la comprobación de duplicado del fiado
/// no se pudo hacer (hay una op viva de saldo cuyo payload
/// no se puede leer). Fail-closed: NO se encola otro cobro
/// «como si no hubiera duplicado».
class FiadoDuplicadoNoVerificable implements Exception {
  const FiadoDuplicadoNoVerificable();
  @override
  String toString() =>
      'No se pudo comprobar si este fiado ya tiene un cobro en cola.';
}

/// 1.49 (A6c-20): la lectura de las ops VIVAS de saldo de
/// fiado, en UN solo sitio (antes duplicada en
/// _cargarDatos y en encolarSaldarFiado). La lectura es la
/// misma; lo que cada llamador hace ante un payload
/// corrupto queda en su decodificacion, documentada en
/// cada sitio: la guarda anti-doble-cobro es fail-closed
/// (P-GES-05) y el listado excluye lo que si decodifica.
Future<List<Map<String, Object?>>> leerOpsSaldarFiadoVivas(
        DatabaseExecutor executor) =>
    executor.query('ops_queue',
        columns: ['payload'],
        where: "tipo = 'saldar_fiado_suplemento' "
            "AND estado NOT IN ('aplicada', 'rechazada')");

Future<bool> encolarSaldarFiado({
  required int ventaId,
  required String fecha,
  required String metodo,
  required double monto,
  required String moneda,
}) async {
  final db = LocalDb.instance;
  final conn = await db.db;
  return conn.transaction((txn) async {
    final vivas = await leerOpsSaldarFiadoVivas(txn);
    for (final o in vivas) {
      try {
        final p =
            jsonDecode(o['payload'] as String) as Map<String, dynamic>;
        if ((p['venta_id'] as num?)?.toInt() == ventaId) return false;
      } catch (e) {
        // P-GES-05: payload ilegible ≠ «no hay duplicado».
        // Fail-closed: se aborta la transacción sin encolar.
        AppLog.error('cuentas_por_cobrar', 'fiado_dup_no_verificable',
            d: '$e');
        throw const FiadoDuplicadoNoVerificable();
      }
    }
    await db.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'saldar_fiado_suplemento',
      payload: payloadSaldarFiado(
        ventaId: ventaId,
        fecha: fecha,
        metodo: metodo,
        monto: monto,
        moneda: moneda,
      ),
      txn: txn,
    );
    await db.marcarFiadoSaldado(ventaId, fecha, txn: txn);
    return true;
  });
}

class _CuentasPorCobrarScreenState
    extends State<CuentasPorCobrarScreen> {
  List<Map<String, dynamic>> _fiados = [];
  Map<int, Map<String, dynamic>> _productos = {};
  Map<int, String> _clientes = {};
  bool _cargando = true;
  // 1.37 (137-10): la carga falló — se pinta error visible
  // con reintento, nunca el vacío sano «Sin fiados
  // pendientes» sobre una lectura rota.
  String? _errorCarga;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  bool _esFiadoPendiente(Map<String, dynamic> v) =>
      esFiadoPendienteVenta(v);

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
      // 1.37 (137-10): y se VE — estado de error con
      // reintento; el héroe combinado también se entera.
      if (mounted) {
        setState(() => _errorCarga = mensajeErrorAmable(e));
      }
      widget.onFalloCarga?.call();
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    setState(() => _cargando = true);
    // 1.49 (A6c-07): precorte en SQL — antes se decodificaban
    // los espejos ENTEROS de ventas, clientes y suplementos
    // para enseñar solo los fiados vivos. Las ventas llegan
    // como candidatas de fiado (el predicado exacto sigue en
    // Dart) y clientes/suplementos solo se leen por los ids
    // que los fiados vivos referencian, que son los únicos
    // que esta pantalla consulta.
    final todas =
        await LocalDb.instance.ventasFiadoCandidatas();
    final tid = AuthService().telegramId;
    final esDueno = AuthService().isOwner;
    // Yunque 1.36 exhaustivo (ED-01): los clientes se leen
    // ANTES de filtrar — la visibilidad del fiado depende de
    // la marca `protegido` de su cliente (fiadosVisiblesPara).
    // 1.49 (A6c-07): solo los deudores de las candidatas —
    // fiadosVisiblesPara no consulta ningún otro cliente.
    final idsDeudores = <int>{};
    for (final v in todas.where(_esFiadoPendiente)) {
      final deudor = (v['fiado_cliente_id'] as num?)?.toInt() ??
          (v['cliente_id'] as num?)?.toInt();
      if (deudor != null) idsDeudores.add(deudor);
    }
    final clientes = await LocalDb.instance
        .mirrorPorIdsCompleto('clientes', idsDeudores.toList());
    // 1.49 (A6c-19): los dos mapas de clientes (por id y
    // de nombres) salen de UNA sola pasada (antes dos
    // recorridos seguidos sobre la misma lista).
    final clientesPorId = <int, Map<String, dynamic>>{};
    final mapaCli = <int, String>{};
    for (final c in clientes) {
      final id = (c['id'] as num?)?.toInt();
      if (id != null) {
        clientesPorId[id] = c;
        mapaCli[id] = '${c['nombre'] ?? 'Cliente $id'}';
      }
    }
    var fiados = fiadosVisiblesPara(
      todas.where(_esFiadoPendiente).toList(),
      clientesPorId,
      esDueno: esDueno,
      telegramId: tid,
    );
    fiados.sort((a, b) =>
        '${a['fecha'] ?? ''}'.compareTo('${b['fecha'] ?? ''}'));

    // Argón #9 (MEDIO): un fiado cobrado offline (op
    // saldar_fiado_suplemento en cola) no debe reaparecer si el
    // espejo se refresca antes de que suba la cola o si la marca
    // optimista se perdió: se excluye todo fiado con cobro
    // pendiente en ops_queue (solo ops vivas: aplicada ya está en
    // el espejo y rechazada no se aplicará).
    final dbOps = await LocalDb.instance.db;
    final opsSaldar = await leerOpsSaldarFiadoVivas(dbOps);
    final cobradosPendientes = <int>{};
    for (final o in opsSaldar) {
      try {
        final p =
            jsonDecode(o['payload'] as String) as Map<String, dynamic>;
        final vid = (p['venta_id'] as num?)?.toInt();
        if (vid != null) cobradosPendientes.add(vid);
      } catch (_) {}
    }
    if (cobradosPendientes.isNotEmpty) {
      fiados = fiados
          .where((v) =>
              !cobradosPendientes.contains((v['id'] as num?)?.toInt()))
          .toList();
    }

    // 1.49 (A6c-07): solo los productos que los fiados vivos
    // referencian (el mapa de abajo no se consulta con otros).
    final idsProds = <int>{};
    for (final v in fiados) {
      final pid = (v['suplemento_id'] as num?)?.toInt();
      if (pid != null) idsProds.add(pid);
    }
    final prods = await LocalDb.instance
        .mirrorPorIdsCompleto('suplementos', idsProds.toList());
    final mapaProd = <int, Map<String, dynamic>>{};
    for (final p in prods) {
      final id = (p['id'] as num?)?.toInt();
      if (id != null) mapaProd[id] = p;
    }
    if (!mounted) return;
    setState(() {
      _fiados = fiados;
      _productos = mapaProd;
      _clientes = mapaCli;
      _errorCarga = null;
      _cargando = false;
    });
    widget.onTotales?.call(totalesFiados(fiados));
  }

  String _textoTotal() {
    // 1.36 H-C3 (136-1035, GF-071): formato de la casa
    // (fmtMonto), no decimales crudos de toStringAsFixed.
    final t = totalesFiados(_fiados);
    final partes = <String>[];
    if (t.cup != 0) partes.add('${fmtMonto(t.cup)} CUP');
    if (t.usd != 0) partes.add('${fmtMonto(t.usd)} USD');
    return partes.isEmpty ? '${fmtMonto(0)} CUP' : partes.join(' · ');
  }

  /// 1.36 H-C3 (136-1035, GF-071): ventas con un cobro en
  /// curso: su botón «Cobrar» queda bloqueado hasta que la
  /// op se encola (o falla), sin doble cobro por doble toque.
  final Set<int> _saldando = {};

  Future<void> _saldar(Map<String, dynamic> v) async {
    final prodId = (v['suplemento_id'] as num?)?.toInt();
    final prod = prodId != null ? _productos[prodId] : null;
    final nombreProd = prod != null
        ? '${prod['nombre'] ?? 'Suplemento'}'
        : 'Suplemento';
    final cliId = (v['fiado_cliente_id'] as num?)?.toInt() ??
        (v['cliente_id'] as num?)?.toInt();
    final nombreCli =
        cliId != null ? (_clientes[cliId] ?? 'Cliente $cliId') : '—';
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    // Yunque 1.34 (C4-3): se salda por el total REGISTRADO.
    final total = totalVentaRegistrado(v);
    final moneda = LocalDb.monedaDe(v);
    // Argón #9 (MEDIO): el cast directo v['id'] as int reventaba
    // con TypeError DESPUÉS de encolar la op si el id no era int.
    // Se valida antes de encolar.
    final ventaId = (v['id'] as num?)?.toInt();
    // P-GES-45: identidad COMPLETA antes de cobrar (id válido
    // y nombre real): sin ella no se abre ni el diálogo.
    if (cliId == null ||
        !identidadCompletaParaCobrar(
            {'id': cliId, 'nombre': _clientes[cliId] ?? ''})) {
      mostrarSnack(context, 'No se puede cobrar: falta la identidad completa del cliente', significado: SignificadoChip.alerta);
      return;
    }
    if (ventaId == null) {
      mostrarSnack(context, 'No se puede cobrar: a esta venta le falta su número de registro', significado: SignificadoChip.alerta);
      return;
    }
    // 136-1035: ya hay un cobro en curso de esta venta.
    if (_saldando.contains(ventaId)) return;
    setState(() => _saldando.add(ventaId));

    // 1.15 V2: selector de método de cobro. Solo el efectivo
    // suma al pendiente CUP (la transferencia va directo a la
    // cuenta del dueño); el método viaja en el payload.
    var metodo = 'efectivo';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => DialogoApp(
          titulo: 'Cobrar fiado',
          iconoTitulo: Icons.payments_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // F2F-29 (117-09): la confirmación va por partes
              // (no un solo Text con saltos) y el total se destaca.
              Text('$nombreProd × $cant'),
              Text('Cliente: $nombreCli'),
              Text('Total a cobrar: ${fmtMonto(total)} $moneda',
                  style: AppTexto.subtitulo),
              const SizedBox(height: 12),
              // 20×20 T2 · S06-105: el selector del método
              // va ANTES de su consecuencia (la frase se
              // leía antes del control que la cambia).
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                      value: 'efectivo', label: Text('Efectivo')),
                  ButtonSegment(
                      value: 'transferencia',
                      label: Text('Transferencia')),
                ],
                selected: {metodo},
                onSelectionChanged: (s) =>
                    setD(() => metodo = s.first),
              ),
              const SizedBox(height: AppEspacio.sm),
              const Text(
                  'Se registrará como cobro normal y se saldará la deuda.'),
              const SizedBox(height: AppEspacio.sm),
              // P-GES-45: la consecuencia del método va
              // escrita en el diálogo (CAMPO-15 en efectivo).
              Text(consecuenciaMetodoCobro(metodo)),
            ],
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            // F2F-29 (117-09): el primario es el de la casa.
            BotonPrimario(
              texto: 'Cobrar',
              expandido: false,
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    if (ok != true) {
      if (mounted) setState(() => _saldando.remove(ventaId));
      return;
    }
    final fechaCobro = hoyHabanaIso();
    // D2-03: op + marca optimista en una transacción y con
    // re-chequeo de duplicado dentro (ver encolarSaldarFiado).
    // P-GES-05: si la comprobación no se pudo hacer (payload
    // ilegible en la cola), NO se cobra «como si no hubiera
    // duplicado»: se avisa y se queda en la lista.
    final bool encolado;
    try {
      encolado = await encolarSaldarFiado(
        ventaId: ventaId,
        fecha: fechaCobro,
        metodo: metodo,
        monto: total,
        moneda: moneda,
      );
    } on FiadoDuplicadoNoVerificable {
      if (mounted) {
        mostrarSnack(context,
            'No se pudo comprobar si este fiado ya tiene un cobro '
            'en cola: no se cobró. Revisa la cola de sincronización.',
            significado: SignificadoChip.error);
      }
      return;
    } catch (e) {
      // 1.50 (A6c-34): la excepción GENÉRICA también se
      // captura — antes solo se capturaba la de duplicado y
      // cualquier otro fallo dejaba el id en _saldando para
      // siempre (la venta quedaba incobrable en la sesión).
      AppLog.error('fiados', 'saldar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo cobrar el fiado: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
      return;
    } finally {
      // 1.50 (A6c-34): el candado se libera SIEMPRE aquí.
      if (mounted) setState(() => _saldando.remove(ventaId));
    }
    if (!encolado) {
      if (mounted) {
        setState(() => _saldando.remove(ventaId));
        mostrarSnack(context,
            'Este fiado ya tiene un cobro pendiente de sincronizar',
            significado: SignificadoChip.alerta);
        _cargar();
      }
      return;
    }
    if (mounted) {
      setState(() {
        _fiados.remove(v);
      });
      // 1.25 T74: el héroe combinado se entera al momento.
      widget.onTotales?.call(totalesFiados(_fiados));
      mostrarSnack(context, 'Fiado cobrado (se sincronizará)', significado: SignificadoChip.exito);
    }
    unawaited(SyncEngine.instance.push());
  }

  @override
  Widget build(BuildContext context) {
    // 1.25 T74: incrustada, solo la lista dentro de la
    // pestaña de «Por cobrar».
    if (widget.incrustada) return _cuerpo();
    return Scaffold(
      appBar: appBarIron( 'Fiados por cobrar'),
      body: Column(
        children: [
          const SyncBanner(compact: true),
          // SL-5 G04-10: la tarjeta de totales en CERO no se
          // pinta (regla de filas en cero de Jc): sin fiados
          // no hay «0 fiado(s) pendiente(s) · 0.00 CUP»
          // ocupando la pantalla; el vacío lo dice _cuerpo.
          if (!_cargando && _fiados.isNotEmpty) _tarjetaTotal(),
          Expanded(child: _cuerpo()),
        ],
      ),
    );
  }

  Widget _tarjetaTotal() {
    return Padding(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Tarjeta(
        child: Row(
          children: [
            IconoModuloBadge.naranja(
                Icons.account_balance_wallet_rounded),
            const SizedBox(width: AppEspacio.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // F2F-29 (117-04): primero el dinero (el dato),
                  // luego el conteo — como en la fila.
                  Text(
                      'Total por cobrar: ${_textoTotal()}',
                      style: AppTexto.subtitulo.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AppColores.naranja)),
                  Text(
                      _fiados.length == 1
                          ? '1 fiado pendiente'
                          : '${_fiados.length} fiados pendientes',
                      style: AppTexto.secundario),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 1.25 T118 (F2-18): chip «hace N días» de un fiado;
  /// ámbar desde 15 días y rojo desde 30 (la lista ya ordena
  /// del más viejo al más nuevo: el chip dice la urgencia).
  Widget _chipAntiguedadFiado(String fechaIso) {
    if (fechaIso.length < 10) return const SizedBox.shrink();
    final f = DateTime.tryParse(fechaIso.substring(0, 10));
    if (f == null) return const SizedBox.shrink();
    final hoy = ahoraHabana();
    final dias = DateTime.utc(hoy.year, hoy.month, hoy.day)
        .difference(DateTime.utc(f.year, f.month, f.day))
        .inDays;
    // 20×20 T2 · S06-109: el chip solo nace cuando la
    // antigüedad URGE (15 días, su propio semáforo):
    // desde el día 1 ocupaba una línea permanente por
    // fila repitiendo lo que la fecha ya dice.
    if (dias < 15) return const SizedBox.shrink();
    final color = dias >= 30
        ? AppColores.error
        : AppColores.alertaOscuro;
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.sm, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadio.sm),
        ),
        child: Text(
          'hace $dias día${dias == 1 ? '' : 's'}',
          style: AppTexto.minuscula
              .copyWith(color: color, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      // 1.36 H-C3 (136-1035, GF-071): esqueleto de la casa
      // en vez del texto de carga suelto.
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: AppEspacio.md),
        child: SkeletonLista(items: 3),
      );
    }
    if (_errorCarga != null) {
      // 1.37 (137-10): un fallo de lectura NO es «sin
      // fiados»: error visible con reintento (la rama de la
      // casa), antes de cualquier vacío.
      return EstadoError(
        titulo: 'No se pudieron cargar los fiados',
        detalle: _errorCarga,
        onReintentar: _cargar,
      );
    }
    if (_fiados.isEmpty) {
      // 1.25 T118 (F2-18): vacío del sistema (antes un texto
      // suelto centrado).
      return const EstadoVacio(
        icono: Icons.receipt_long_rounded,
        titulo: 'Sin fiados pendientes',
        subtitulo: 'Nadie debe suplementos ahora mismo.',
      );
    }
    // 1.36 H-C3 (136-1035, GF-071): la pantalla
    // independiente también se refresca tirando (antes solo
    // la incrustada heredaba el refresco de su pantalla).
    final lista = ListView.builder(
      controller: widget.controladorLista,
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md),
      itemCount: _fiados.length,
      itemBuilder: (ctx, i) {
        final v = _fiados[i];
        final prodId =
            (v['suplemento_id'] as num?)?.toInt();
        final prod =
            prodId != null ? _productos[prodId] : null;
        final nombreProd = prod != null
            ? '${prod['nombre'] ?? 'Suplemento'}'
            : 'Suplemento';
        final cliId =
            (v['fiado_cliente_id'] as num?)?.toInt() ??
                (v['cliente_id'] as num?)?.toInt();
        final nombreCli = cliId != null
            ? (_clientes[cliId] ?? 'Cliente $cliId')
            : 'Sin cliente';
        final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
        // F2F-29 (117-03): moneda normalizada de la casa, como
        // en los totales (nada de «usd» crudo en la fila).
        final moneda = LocalDb.monedaDe(v);
        final fecha = '${v['fecha'] ?? ''}';
        return Tarjeta(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: IconoModuloBadge.naranja(
                Icons.person_outline_rounded),
            // 20×20 T2 · S06-110: el protagonista de la
            // fila es el CLIENTE (quien debe), no el
            // producto: el producto baja al subtítulo.
            title: Text(nombreCli,
                style: AppTexto.cuerpo
                    .copyWith(fontWeight: FontWeight.w600)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // F2F-29 (117-08): sin cantidad no hay «× 0».
                Text(cant > 0 ? '$nombreProd × $cant' : nombreProd,
                    style: AppTexto.secundario),
                // F2F-29 (117-08): sin fecha no hay línea de fecha.
                if (fecha.trim().isNotEmpty)
                  Text(fmtFecha(fecha), style: AppTexto.secundario),
                // 1.39 G-E-09: el monto baja al subtítulo
                // (ver la nota del trailing): sale de la
                // columna trailing para que el botón de
                // 40 dp quepa sin desbordar la ranura.
                // 20×20 T2 · S06-114: con total 0 la línea
                // del monto no se pinta.
                if (totalVentaRegistrado(v) > 0)
                  Text(
                      // F2F-29 (117-03): fmtMonto, no toStringAsFixed.
                      '${fmtMonto(totalVentaRegistrado(v))} $moneda',
                      style: AppTexto.cuerpo.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AppColores.naranja)),
                // F2-18: antigüedad del fiado con semáforo —
                // la fecha ya estaba y no se usaba.
                _chipAntiguedadFiado(fecha),
              ],
            ),
            isThreeLine: true,
            trailing: TextButton(
              // 136-1035: bloqueado hasta que la op
              // del cobro queda encolada.
              // Jornada 1.37 S-13: botón COMPACTO — el
              // TextButton por defecto (48 dp) + el monto
              // desbordaban la ranura trailing del
              // ListTile (56 dp) por 13 px a 420×800 con
              // Roboto real: la columna se pintaba
              // recortada en campo.
              // 1.39 G-E-09: alto 32 → 40 dp (diana usable
              // para una acción de dinero repetida). Con el
              // monto en el subtítulo, el trailing es solo
              // el botón (40 dp) y cabe en la ranura sin
              // volver al desborde de S-13: monto + 40 dp
              // en la columna desbordaba por 5 px (cazado
              // por jornada137_fiado S-13 en este carril).
              style: TextButton.styleFrom(
                // F2F-29 (117-02): «Cobrar» a la altura de la casa
                // (48 dp) — la fila es alta (tres líneas) y cabe sin
                // volver al desborde de ancho de S-13.
                minimumSize: const Size(64, 48),
                padding:
                    const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed:
                  _saldando.contains((v['id'] as num?)?.toInt())
                      ? null
                      : () => _saldar(v),
              child: const Text('Cobrar'),
            ),
          ),
        );
      },
    );
    if (widget.incrustada) return lista;
    // 1.50 (A6c-35): el refresco pasa por _cargar (el
    // envoltorio con try/catch/finally) — directo a
    // _cargarDatos, un fallo sin datos previos dejaba el
    // esqueleto eterno sin mensaje.
    return RefrescoIron(onRefresh: _cargar, child: lista);
  }
}
