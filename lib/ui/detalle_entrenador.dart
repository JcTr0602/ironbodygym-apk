/// Detalle / historial por entrenador (v1.0.16).
///
/// Mejoras v1.0.16:
/// 1. Lista de cobros del período (tocable -> ficha del cliente)
/// 2. Incluye pagos diarios en los totales
/// 3. Estado de entrega (entregado vs pendiente)
/// 4. Inscripciones con nombre del cliente
/// 5. Comparativa vs período anterior (la de entrenadores
///    entre sí vive en su pantalla: F3-16)
/// 6. Días compactos (solo con actividad)
/// 7. Actividad por día (barras contra el mejor día)
/// 8. Promedio diario + mejor día
/// 9. Filtros: semana / mes / últimos 90 días
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../entrenador_identidad.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'avatar_entrenador.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'comparativa_entrenadores.dart';
import 'ficha.dart';
import 'skeleton.dart';
import 'widgets.dart';
import '../app_log.dart';

/// 1.39 G8-01 (consolidado nº10, dinero): ¿esta fila suma al
/// «pendiente a entregar» del detalle? SOLO efectivo (una
/// transferencia nunca se entrega en mano), no liquidada ya,
/// y nunca si quien cobró es el dueño (CAMPO-15). PURO.
bool sumaPendienteDetalle(
  Map<String, dynamic> fila, {
  required bool esDiario,
  required bool cubiertoLiquidacion,
  required bool cobradorEsDueno,
}) {
  if (!esPendiente(fila['entregado'])) return false;
  if (cubiertoLiquidacion || cobradorEsDueno) return false;
  if (esDiario) return esPagoDiarioEfectivo(fila);
  return '${fila['metodo'] ?? 'efectivo'}' == 'efectivo';
}

/// 1.39 G8-01: ¿el pago queda fuera del detalle como cobro?
/// Cortesías y promos no son cobro (monto 0, sin dinero que
/// entregar), y las cuentas de prueba no son clientes. PURO.
bool pagoExcluidoDetalle(
  Map<String, dynamic> p, {
  required Set<int> cuentasPrueba,
}) {
  final metodo = '${p['metodo'] ?? ''}';
  if (metodo == 'cortesia' || metodo == 'promo') return true;
  final cid = (p['cliente_id'] as num?)?.toInt();
  return cid != null && cuentasPrueba.contains(cid);
}

class DetalleEntrenadorScreen extends StatefulWidget {
  final String nombre;

  /// 1.25 T86: la identidad del entrenador (telegram_id)
  /// cuando quien navega la conoce (la comparativa la
  /// trae de su agrupación por ID). Sin ella, la
  /// pantalla la resuelve por nombre desde usuarios_apk.
  final int? telegramId;
  const DetalleEntrenadorScreen(
      {super.key, required this.nombre, this.telegramId});

  @override
  State<DetalleEntrenadorScreen> createState() =>
      _DetalleEntrenadorScreenState();
}

class _DetalleEntrenadorScreenState extends State<DetalleEntrenadorScreen> {
  bool _cargando = true;
  // 1.39 G-A-28 (patrón 136-802): la última carga falló —
  // el build pinta el error, no los ceros ni el filtro
  // anterior como si fueran el dato vigente.
  bool _errorCarga = false;
  // Hy4 G#38: generación de carga — el bloque
  // reinicio+acumulación+publicación es síncrono, pero
  // una carga del filtro viejo que termina después que
  // la del nuevo dejaba SUS totales bajo el filtro
  // nuevo; la guarda va ANTES del reinicio de campos.
  int _genCarga = 0;
  // 0 = semana, 1 = mes, 2 = últimos 90 días (rodantes;
  // F3-27: antes se llamaba «trimestre» y no lo era).
  int _filtro = 1;
  // F3-27: los cobros se cortaban en 50 con un «…y N más»
  // sin salida; ahora la lista se despliega entera.
  bool _verTodosCobros = false;

  double _total = 0;
  int _nCobros = 0;
  int _nDiarios = 0;
  double _entregado = 0;
  double _pendiente = 0;
  // P-GES-04 (1.48, B10-P4): lo cobrado por transferencia va
  // en su PROPIA cubeta — no es efectivo en mano y NUNCA se
  // pinta «Entregado» (antes todo lo no pendiente caía en
  // _entregado y la transferencia se anunciaba entregada).
  double _transferencia = 0;
  // 20×20 T5 · S08-78: lo cobrado por el DUEÑO en efectivo
  // va en su PROPIA cubeta, como la transferencia — no es
  // pendiente (nunca estuvo en la gaveta del entrenador)
  // pero tampoco es «entregado» por él: antes caía en
  // _entregado y el detalle anunciaba como entregado un
  // dinero que el entrenador nunca tuvo en mano.
  double _cobradoDueno = 0;
  double _totalAnterior = 0;
  // F2G-01: desglose del total para reconciliarlo con la lista
  // visible de «Cobros» (pagos + diarios, cada uno con su importe).
  double _totalPagos = 0;
  double _totalDiariosMonto = 0;
  // 1.50 A9b-22: bolsa agregada ambiguo/legacy — filas
  // sin ID con un nombre compartido por dos entrenadores:
  // no se atribuyen a nadie en lo personal y se avisan.
  // 20×20 T3 · S08-75: la bolsa de ambiguos va SEPARADA
  // por período (actual y anterior en contadores
  // distintos) — antes un mismo contador sumaba ambos
  // y el aviso mezclaba dos meses en una cifra.
  int _ambiguosNActual = 0;
  double _ambiguosMontoActual = 0;
  int _ambiguosNAnterior = 0;
  double _ambiguosMontoAnterior = 0;
  // 20×20 T3 · S08-76: las inscripciones ambiguas
  // también se cuentan (antes se descartaban en
  // silencio; pagos y diarios sí generaban aviso).
  int _ambiguosInscripciones = 0;
  double _promedioDia = 0;
  String _mejorDia = '';
  double _mejorDiaMonto = 0;
  List<Map<String, dynamic>> _cobros = [];
  List<Map<String, dynamic>> _inscripciones = [];
  List<Map<String, dynamic>> _diasActivos = [];
  // {nombre, total} de otros entrenadores en el mismo período

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// 1.25 T86: mi telegram_id (el de la navegación o el
  /// resuelto por nombre). Los PAGOS se atribuyen por
  /// ID con filaEsDelEntrenador: un tocayo ya no mezcla
  /// sus cobros aquí.
  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    // (1.36 H-B4 136-869) el finally solo publica si esta
    // carga sigue siendo la vigente.
    final genEstaCarga = _genCarga + 1;
    try {
      await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // 1.39 G-A-28: y se VE — solo si esta carga sigue
      // siendo la vigente (una vieja no pinta su error
      // sobre el filtro nuevo).
      if (mounted && genEstaCarga == _genCarga) {
        setState(() => _errorCarga = true);
      }
    } finally {
      if (mounted && _cargando && genEstaCarga == _genCarga) {
        setState(() => _cargando = false);
      }
    }
  }

  /// 1.49 (A9f-09): la clasificación de UN cobro en
  /// transferencia / pendiente / entregado, ÚNICA: la
  /// repetían el bucle de pagos y el de diarios con las
  /// mismas reglas (P-GES-04 y G8-01). Lo propio de cada
  /// fuente es solo cómo se decide «es transferencia» y
  /// la clave de liquidación cubierta.
  void _clasificarCobro({
    required bool esTransferencia,
    required Map<String, dynamic> fila,
    required bool esDiario,
    required bool cubiertoLiquidacion,
    required bool cobradorEsDueno,
    required double monto,
  }) {
    if (esTransferencia) {
      _transferencia += monto;
    } else if (sumaPendienteDetalle(fila,
        esDiario: esDiario,
        cubiertoLiquidacion: cubiertoLiquidacion,
        cobradorEsDueno: cobradorEsDueno)) {
      _pendiente += monto;
    } else if (cobradorEsDueno) {
      // S08-78: cobrado por el dueño — su cubeta, no la
      // del entregado del entrenador.
      _cobradoDueno += monto;
    } else {
      _entregado += monto;
    }
  }

  Future<void> _cargarDatos() async {
    final gen = ++_genCarga;
    setState(() => _cargando = true);
    // 1.39 G-A-28: el reinicio de campos va ANTES de la
    // primera lectura (patrón 136-802). Estaba tras las
    // lecturas: si una lanzaba, quedaban los valores del
    // filtro anterior (o ceros de la primera carga) y se
    // pintaban como dato del filtro vigente. Aquí la
    // generación acaba de nacer y es la vigente; las
    // lecturas van a locales y la acumulación sigue
    // tras el chequeo de generación de abajo.
    _total = 0;
    _nCobros = 0;
    _nDiarios = 0;
    _entregado = 0;
    _pendiente = 0;
    _transferencia = 0;
    _cobradoDueno = 0;
    _totalAnterior = 0;
    _totalPagos = 0;
    _totalDiariosMonto = 0;
    _ambiguosNActual = 0;
    _ambiguosMontoActual = 0;
    _ambiguosNAnterior = 0;
    _ambiguosMontoAnterior = 0;
    _ambiguosInscripciones = 0;
    _promedioDia = 0;
    _mejorDia = '';
    _mejorDiaMonto = 0;
    _cobros = [];
    _inscripciones = [];
    _diasActivos = [];
    final porDia = <String, double>{};
    // (1.36 H-B4 136-869) _miTid se resuelve LOCAL y solo
    // se publica si esta generación gana.
    final miTid = widget.telegramId ??
        await telegramIdDeEntrenador(widget.nombre);
    final ahora = ahoraHabana();

    // Rango según filtro
    late DateTime inicio;
    late DateTime inicioAnterior;
    late DateTime finAnterior;
    switch (_filtro) {
      case 0: // semana (lunes-domingo)
        final dow = ahora.weekday;
        inicio = ahora.subtract(Duration(days: dow - 1));
        inicioAnterior = inicio.subtract(const Duration(days: 7));
        finAnterior = inicio.subtract(const Duration(days: 1));
        break;
      case 2: // últimos 90 días rodantes
        inicio = ahora.subtract(const Duration(days: 90));
        inicioAnterior = inicio.subtract(const Duration(days: 90));
        finAnterior = inicio.subtract(const Duration(days: 1));
        break;
      default: // mes
        inicio = DateTime(ahora.year, ahora.month, 1);
        final mesAnt = ahora.month == 1 ? 12 : ahora.month - 1;
        final anioAnt = ahora.month == 1 ? ahora.year - 1 : ahora.year;
        inicioAnterior = DateTime(anioAnt, mesAnt, 1);
        finAnterior = DateTime(ahora.year, ahora.month, 1)
            .subtract(const Duration(days: 1));
    }
    final iniStr = _iso(inicio);

    bool enRango(String? fecha) =>
        fecha != null && fecha.compareTo(iniStr) >= 0;
    bool enAnterior(String? fecha) =>
        fecha != null &&
        fecha.compareTo(_iso(inicioAnterior)) >= 0 &&
        fecha.compareTo(_iso(finAnterior)) <= 0;

    // v1.3.4 (ítem 2): columna `fecha` indexada en vez de allMirror;
    // trae desde el inicio del período anterior (los filtros enRango /
    // enAnterior se aplican en Dart como antes).
    // Argón 1.25 (menor): el detalle debe cuadrar con
    // comparativaEntrenadores — fuera los pagos cuya
    // anulación sigue en cola y los de Cuentas a la
    // Casa (antes sumaban aquí y no allí).
    // 1.39 G8-01: eliminados y cuentas de prueba fuera del
    // detalle (cobros e inscripciones), y cruce con las
    // liquidaciones para no pintar como pendiente lo ya
    // liquidado aunque el espejo aún no traiga entregado=1.
    // 1.49 (A9f-02): las lecturas son independientes y se
    // lanzan JUNTAS en vez de pagarse en serie en cada cambio
    // de filtro; y los diarios se leen POR RANGO desde el
    // inicio del período anterior — el bucle solo consume
    // filas de ahí en adelante ('9999-12-31' = sin techo,
    // como el enRango de hoy, que no acota por arriba) — en
    // vez del espejo entero de pagos_diarios.
    final fPagos = LocalDb.instance.pagosDesde(_iso(inicioAnterior));
    final fAnulados = LocalDb.instance.pagosAnuladosEnCola();
    final fCasas = LocalDb.instance.idsCuentasCasa();
    final fEliminados = LocalDb.instance.idsClientesEliminados();
    final fDiarios = LocalDb.instance.mirrorPorFecha(
        'pagos_diarios', 'fecha', _iso(inicioAnterior), '9999-12-31');
    final fClientes = LocalDb.instance.allMirror('clientes');
    final fCubiertos = miTid == null
        ? Future.value(const <String>{})
        : idsLiquidados(miTid);
    final pagos = await fPagos;
    final anuladosCola = await fAnulados;
    final casasDetalle = await fCasas;
    final eliminadosDetalle = await fEliminados;
    final diarios = await fDiarios;
    final clientes = await fClientes;
    final pruebaDetalle = <int>{
      for (final c in clientes)
        if (esClienteDePrueba(c)) (c['id'] as num?)?.toInt() ?? -1,
    }..remove(-1);
    final cubiertosDetalle = await fCubiertos;
    // 1.50 A9b-22: nombres compartidos del canon (para
    // no atribuir por nombre lo que es de dos).
    final ambiguosDetalle = nombresAmbiguosEntrenadores(
        await nombresCanonEntrenadores());
    final cobradorEsDueno =
        miTid != null && AuthService.esDelDueno(miTid);
    final nombrePorId = <int, String>{};
    for (final c in clientes) {
      final id = (c['id'] as num?)?.toInt();
      if (id != null) {
        nombrePorId[id] = '${c['nombre'] ?? 'Cliente $id'}';
      }
    }

    // Hy4 G#38: si el filtro cambió mientras esta carga
    // leía, no toca los campos compartidos ni publica.
    // (El reinicio de campos ya ocurrió al nacer esta
    // generación — G-A-28; aquí solo se acumula.)
    if (gen != _genCarga) return;

    for (final p in pagos) {
      if (esPagoAnulado(p, anuladosCola)) continue;
      final cidCasa = (p['cliente_id'] as num?)?.toInt();
      if (cidCasa != null && casasDetalle.contains(cidCasa)) {
        continue;
      }
      // 1.39 G8-01: cortesías/promos no son cobro y las
      // cuentas de prueba no son clientes.
      if (pagoExcluidoDetalle(p, cuentasPrueba: pruebaDetalle)) {
        continue;
      }
      // 1.39 G8-01: la fecha de negocio es la HABANERA
      // (fechaNegocioHabana convierte los timestamps con
      // zona); fechaCorta cortaba el texto UTC y movía el
      // día de los cobros de la noche.
      final fecha = fechaNegocioHabana(p['fecha']);
      final monto = (p['monto'] as num?)?.toDouble() ?? 0;
      // T86: por ID cuando la fila lo trae (el nombre
      // queda para las filas viejas sin telegram_user_id).
      // 1.50 A9b-22: clasificación con ambigüedad — la
      // fila sin ID de un nombre compartido va a la bolsa
      // agregada, no a las cifras personales de nadie.
      final atribPago = clasificarFilaEntrenador(p,
          telegramId: miTid,
          nombre: widget.nombre,
          nombresAmbiguos: ambiguosDetalle);
      if (atribPago == AtribucionFilaEntrenador.ambigua) {
        // 20×20 T3 · S08-75: cada período a su bolsa.
        if (enRango(fecha)) {
          _ambiguosNActual++;
          _ambiguosMontoActual += monto;
        } else if (enAnterior(fecha)) {
          _ambiguosNAnterior++;
          _ambiguosMontoAnterior += monto;
        }
        continue;
      }
      final mio = atribPago == AtribucionFilaEntrenador.propia;
      if (enAnterior(fecha) && mio) _totalAnterior += monto;
      if (!mio || !enRango(fecha)) continue;
      _total += monto;
      _totalPagos += monto;
      _nCobros++;
      // 1.39 G8-01: pendiente SOLO efectivo no liquidado
      // (y nunca del dueño, CAMPO-15); el resto es entregado.
      // P-GES-04: la transferencia se separa ANTES — no es
      // efectivo en mano y nunca se pinta «Entregado».
      _clasificarCobro(
        esTransferencia: clasificarMetodoPago(p['metodo']) ==
            ClaseMetodoPago.transferencia,
        fila: p,
        esDiario: false,
        cubiertoLiquidacion:
            cubiertosDetalle.contains('pagos:${p['id']}'),
        cobradorEsDueno: cobradorEsDueno,
        monto: monto,
      );
      porDia[fecha] = (porDia[fecha] ?? 0) + monto;
      final cid = (p['cliente_id'] as num?)?.toInt() ?? 0;
      _cobros.add({
        'cliente_id': cid,
        'cliente_nombre': nombrePorId[cid] ?? 'Cliente $cid',
        'monto': monto,
        'fecha': fecha,
        'periodo': '${p['periodo'] ?? 'mensual'}',
        'metodo': '${p['metodo'] ?? 'efectivo'}',
      });
    }
    // Pagos diarios del entrenador (idea 2)
    for (final d in diarios) {
      // 1.39 G8-01: fecha de negocio habanera, como en pagos.
      final fecha = fechaNegocioHabana(d['fecha']);
      final total = (d['total'] as num?)?.toDouble() ?? 0;
      // 1.25 cierre (autoauditoría ronda 2): los
      // diarios se atribuyen por ID como los pagos
      // (en pagos_diarios, registrado_por ES el
      // telegram_id); por nombre, un tocayo mezclaba
      // sus diarios en este total. El nombre queda de
      // respaldo para filas sin ID, vía la misma pura.
      // 1.50 A9b-22: misma clasificación en diarios.
      final atribDiario = clasificarFilaEntrenador(
        {...d, 'telegram_user_id': d['registrado_por']},
        telegramId: miTid,
        nombre: widget.nombre,
        nombresAmbiguos: ambiguosDetalle,
      );
      if (atribDiario == AtribucionFilaEntrenador.ambigua) {
        // 20×20 T3 · S08-75: cada período a su bolsa.
        if (enRango(fecha)) {
          _ambiguosNActual++;
          _ambiguosMontoActual += total;
        } else if (enAnterior(fecha)) {
          _ambiguosNAnterior++;
          _ambiguosMontoAnterior += total;
        }
        continue;
      }
      final mio = atribDiario == AtribucionFilaEntrenador.propia;
      if (!mio) continue;
      if (enAnterior(fecha)) _totalAnterior += total;
      if (!enRango(fecha)) continue;
      _total += total;
      _totalDiariosMonto += total;
      // F2G-01: el diario también es una fila de «Cobros» — si no
      // está en la lista, el total no se puede reconciliar a ojo.
      final cidDiario = (d['cliente_id'] as num?)?.toInt() ?? 0;
      _cobros.add({
        'cliente_id': cidDiario,
        'cliente_nombre': 'Pago diario',
        'monto': total,
        'fecha': fecha,
        'periodo': 'diario',
        'metodo': esPagoDiarioEfectivo(d) ? 'efectivo' : 'transferencia',
      });
      _nDiarios += (d['cantidad'] as num?)?.toInt() ?? 0;
      // 1.39 G8-01: el diario pendiente solo suma si es en
      // efectivo (esPagoDiarioEfectivo), no liquidado y no
      // del dueño.
      // P-GES-04: el diario por transferencia va a su cubeta,
      // no a «Entregado».
      _clasificarCobro(
        esTransferencia: !esPagoDiarioEfectivo(d),
        fila: d,
        esDiario: true,
        cubiertoLiquidacion:
            cubiertosDetalle.contains('pagos_diarios:${d['id']}'),
        cobradorEsDueno: cobradorEsDueno,
        monto: total,
      );
      porDia[fecha] = (porDia[fecha] ?? 0) + total;
    }
    // Inscripciones con nombre (idea 4)
    for (final c in clientes) {
      // 1.39 G8-01: fuera clientes eliminados y de prueba.
      final cidInsc = (c['id'] as num?)?.toInt();
      if (cidInsc != null &&
          (eliminadosDetalle.contains(cidInsc) ||
              pruebaDetalle.contains(cidInsc))) {
        continue;
      }
      final fecha = fechaNegocioHabana(c['fecha_inscripcion']);
      if (!enRango(fecha)) continue;
      // (1.36 H-B4 136-870) atribución por telegram id
      // cuando registrado_por lo trae (normalizado), con
      // el nombre como respaldo — la misma pura de pagos.
      // 1.50 A9b-22: la inscripción ambigua tampoco se
      // atribuye en lo personal.
      // 20×20 T3 · S08-76: pero se CUENTA — el descarte
      // ya no es silencioso; el aviso de abajo la nombra.
      final atribInsc = clasificarFilaEntrenador(
        {...c, 'telegram_user_id': c['registrado_por']},
        telegramId: miTid,
        nombre: widget.nombre,
        nombresAmbiguos: ambiguosDetalle,
      );
      if (atribInsc == AtribucionFilaEntrenador.ambigua) {
        _ambiguosInscripciones++;
        continue;
      }
      if (atribInsc != AtribucionFilaEntrenador.propia) {
        continue;
      }
      final id = (c['id'] as num?)?.toInt() ?? 0;
      _inscripciones.add({
        'cliente_id': id,
        'nombre': '${c['nombre'] ?? 'Cliente $id'}',
        'fecha': fechaCorta(fecha, 10),
      });
    }
    _cobros.sort((a, b) =>
        '${b['fecha']}'.compareTo('${a['fecha']}'));
    _inscripciones.sort((a, b) =>
        '${b['fecha']}'.compareTo('${a['fecha']}'));

    // Días con actividad (idea 6)
    final diasOrdenados = porDia.keys.toList()..sort();
    _diasActivos = [
      for (final f in diasOrdenados)
        {'fecha': f, 'monto': porDia[f]!}
    ];
    // Promedio y mejor día (idea 8). F3-15: el promedio es
    // por día CON ACTIVIDAD (la etiqueta lo dice: dividir
    // entre los días del período mezclaría días sin turno).
    final nDias = diasOrdenados.length;
    _promedioDia = nDias > 0 ? _total / nDias : 0;
    _mejorDia = '';
    _mejorDiaMonto = 0;
    for (final f in diasOrdenados) {
      if (porDia[f]! > _mejorDiaMonto) {
        _mejorDiaMonto = porDia[f]!;
        _mejorDia = f;
      }
    }
    // G-A-28: la publicación con éxito limpia el error.
    _errorCarga = false;
    if (mounted) setState(() => _cargando = false);
  }

  // 1.49 (A9f-12): el formateador es isoDia (tiempo.dart).
  String _iso(DateTime d) => isoDia(d);

  String _nombrePeriodo() =>
      const ['esta semana', 'este mes', 'últimos 90 días'][_filtro];
  String _nombreAnterior() =>
      const ['semana anterior', 'mes anterior', '90 días anteriores'][
          _filtro];

  @override
  Widget build(BuildContext context) {
    // P2#9: pantalla de admin sin guarda de dueño.
    if (!AuthService().isOwner) {
      return pantallaSoloDueno(
          appBar: appBarIron( widget.nombre),
          subtitulo: 'Solo el dueño ve esta pantalla.');
    }
    return Scaffold(
      appBar: appBarIron( widget.nombre),
      body: Column(
        children: [
          const SyncBanner(),
          // Filtros (idea 9)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: SegmentedButton<int>(
                            style: ButtonStyle(
                // F2G-13: suelo táctil de 48 dp en la llamada.
                minimumSize:
                    WidgetStateProperty.all(const Size(0, 48)),
              ),
segments: const [
                ButtonSegment(
                    value: 0, label: Text('Semana')),
                ButtonSegment(value: 1, label: Text('Mes')),
                ButtonSegment(
                    value: 2, label: Text('90 días')),
              ],
              selected: {_filtro},
              onSelectionChanged: (s) {
                setState(() => _filtro = s.first);
                _cargar();
              },
            ),
          ),
          Expanded(
            child: _cargando
                // 1.35 (UI-09): esqueleto de ficha.
                ? const SkeletonFicha()
                // 1.39 G-A-28: con la carga fallida, error
                // con reintento en lugar de los totales.
                : _errorCarga
                    ? EstadoError(
                        titulo: 'No se pudo cargar el detalle',
                        onReintentar: _cargar,
                      )
                    : RefrescoIron(
                    onRefresh: _cargar,
                    child: ListView(
                      padding: const EdgeInsets.all(AppEspacio.lg),
                      children: [
                        // 1.25 T83: cabecera con la cara del
                        // entrenador (su foto de usuario o
                        // su inicial con su color).
                        Row(
                          children: [
                            AvatarEntrenador(
                                nombre: widget.nombre, tamano: 56),
                            const SizedBox(width: AppEspacio.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  // DES-NE-10 (aprobada por Jc
                                  // 2026-11-21): el nombre ya lo
                                  // titula el AppBar — la
                                  // cabecera del cuerpo dice el
                                  // rol y el período, sin
                                  // repetirlo.
                                  const Text('Entrenador',
                                      style: AppTexto.subtitulo),
                                  Text(_nombrePeriodo(),
                                      style: AppTexto.secundario),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppEspacio.md),
                        // F2G-01: sin actividad no se pintan tarjetas
                        // de Total/Promedio/Comparativa en cero: un
                        // solo vacío que lo dice una vez.
                        if (_total <= 0 && _cobros.isEmpty)
                          const EstadoVacio(
                            icono: Icons.inbox_rounded,
                            titulo: 'Sin actividad en este período',
                            subtitulo:
                                'Este entrenador no cobró nada en el período elegido.',
                          )
                        else ...[
                        // Resumen
                        Row(
                          children: [
                            Expanded(
                              child: _tarjeta(
                                  'Total ${_nombrePeriodo()}',
                                  fmtMonto(_total),
                                  'CUP',
                                  '$_nCobros cobros'
                                  '${_nDiarios > 0 ? ' · $_nDiarios diarios' : ''}'
                                  // F2G-01: desglose que reconcilia el
                                  // total con la lista de Cobros.
                                  '\nPagos: ${fmtMonto(_totalPagos)} CUP'
                                  '${_totalDiariosMonto > 0 ? ' · Diarios: ${fmtMonto(_totalDiariosMonto)} CUP' : ''}'),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _tarjeta(
                                  'Promedio / mejor día',
                                  fmtMonto(_promedioDia),
                                  'CUP/día activo',
                                  _mejorDia.isEmpty
                                      ? 'sin actividad'
                                      : '${fmtFecha(_mejorDia)}: ${fmtMonto(_mejorDiaMonto)} CUP'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        // 1.50 A9b-22: aviso de la bolsa
                        // ambiguo/legacy (las estadísticas
                        // personales legadas bajan: esas
                        // filas ya no se atribuyen a nadie).
                        // 20×20 T3 · S08-75 + S08-76: el
                        // aviso separa el período actual del
                        // anterior y nombra también las
                        // inscripciones ambiguas.
                        if (_ambiguosNActual > 0 ||
                            _ambiguosNAnterior > 0 ||
                            _ambiguosInscripciones > 0) ...[
                          Text(
                            [
                              if (_ambiguosNActual > 0)
                                '$_ambiguosNActual cobros antiguos sin '
                                    'identificador de este período '
                                    'llevan un nombre compartido por '
                                    'dos entrenadores: no se '
                                    'atribuyen a nadie y quedan '
                                    'fuera de estas cifras '
                                    '(${fmtMonto(_ambiguosMontoActual)} CUP)',
                              if (_ambiguosNAnterior > 0)
                                '$_ambiguosNAnterior del período '
                                    'anterior '
                                    '(${fmtMonto(_ambiguosMontoAnterior)} CUP)',
                              if (_ambiguosInscripciones > 0)
                                '$_ambiguosInscripciones '
                                    'inscripciones ambiguas '
                                    'tampoco se atribuyen',
                            ].join(' · ') +
                                '.',
                            style: AppTexto.metadato.copyWith(
                                color: AppColores.alertaTexto(context)),
                          ),
                          const SizedBox(height: 12),
                        ],
                        // Estado de entrega (idea 3)
                        // DES-NE-10: sin cobros en el período la
                        // sección no se pinta (sus dos filas en
                        // cero no dicen nada; la barra ya se
                        // condicionaba al total).
                        if (_total > 0)
                        _seccion(Icons.outbox_rounded, 'Estado de entrega', [
                          // 20×20 T2 · S08-82: cada línea en
                          // cero no se pinta (si todo fue por
                          // transferencia, Entregado y
                          // Pendiente eran dos ceros y la
                          // cifra real iba en la tercera).
                          if (_entregado > 0)
                            Text(
                                'Entregado: ${fmtMonto(_entregado)} CUP',
                                style: const TextStyle(
                                    color: AppColores.exito,
                                    fontWeight:
                                        FontWeight.w500)),
                          if (_pendiente > 0)
                            Text(
                                'Pendiente: ${fmtMonto(_pendiente)} CUP',
                                style: const TextStyle(
                                    color: AppColores.alerta,
                                    fontWeight:
                                        FontWeight.w500)),
                          // P-GES-04: la transferencia se nombra
                          // aparte — fue directo al banco, no es
                          // efectivo entregado ni por entregar.
                          if (_transferencia > 0)
                            Text(
                                'Por transferencia: ${fmtMonto(_transferencia)} CUP '
                                '(directo al banco)',
                                style: const TextStyle(
                                    color: AppColores
                                        .metodoTransferencia,
                                    fontWeight:
                                        FontWeight.w500)),
                          // 20×20 T5 · S08-78: lo cobrado por
                          // el dueño se nombra aparte — no
                          // pasó por la gaveta del entrenador:
                          // ni es su entregado ni su pendiente.
                          if (_cobradoDueno > 0)
                            Text(
                                'Cobrado por el dueño: ${fmtMonto(_cobradoDueno)} CUP '
                                '(no pasó por el entrenador)',
                                style: const TextStyle(
                                    color: AppColores
                                        .metodoTransferencia,
                                    fontWeight:
                                        FontWeight.w500)),
                          const SizedBox(height: 8),
                          if (_total > 0)
                            ClipRRect(
                              borderRadius:
                                  BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                // P-GES-04: la barra mide el
                                // efectivo (entregado sobre
                                // entregado+pendiente), no el
                                // total con transferencias.
                                value: (_entregado +
                                            _pendiente) >
                                        0
                                    ? (_entregado /
                                            (_entregado +
                                                _pendiente))
                                        .clamp(0.0, 1.0)
                                    : 0.0,
                                backgroundColor: AppColores
                                    .alerta
                                    .withValues(alpha: 0.3),
                                valueColor:
                                    const AlwaysStoppedAnimation<
                                            Color>(
                                        AppColores.exito),
                                minHeight: 8,
                              ),
                            ),
                        ]),
                        // Comparativa (idea 5). F3-16: la
                        // lista de «otros» que vivía aquí sumaba
                        // SOLO pagos (sin diarios) mientras el
                        // total propio incluía ambos: la
                        // comparación salía desigual. La
                        // comparativa entre entrenadores es la
                        // de su pantalla (con ventas y dosis);
                        // aquí queda la fila contra el período
                        // anterior — consistente — y el enlace.
                        _seccion(Icons.bar_chart_rounded, 'Comparativa', [
                          _filaComparativa(
                              'Vs ${_nombreAnterior()}',
                              _totalAnterior,
                              _total),
                          const Divider(height: 12),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              icon: const Icon(
                                  Icons.bar_chart_rounded, size: 18),
                              label: const Text(
                                  'Ver comparativa entre entrenadores'),
                              onPressed: () => Navigator.of(context)
                                  .push(RutaIron(
                                      builder: (_) =>
                                          const ComparativaEntrenadoresScreen())),
                            ),
                          ),
                        ]),
                        ],
                        // Actividad por día (ideas 6 y 7)
                        if (_diasActivos.isNotEmpty)
                          _seccion(Icons.calendar_today_rounded, 'Actividad por día', [
                            // 1.49 (A9f-04): las filas por día se
                            // construyen con constructor perezoso
                            // (antes, for ansioso dentro de la
                            // sección). Mismo contenido y orden;
                            // shrinkWrap y física inerte porque
                            // la sección vive en el ListView de
                            // la pantalla.
                            ListView.builder(
                              shrinkWrap: true,
                              physics:
                                  const NeverScrollableScrollPhysics(),
                              itemCount: _diasActivos.length,
                              itemBuilder: (_, i) {
                                final d = _diasActivos[i];
                                return Padding(
                                padding:
                                    const EdgeInsets.only(
                                        bottom: 6),
                                child: Row(
                                  children: [
                                    Flexible(
                                      flex: 4,
                                      child: Text(
                                        fmtFecha(
                                            d['fecha']),
                                        overflow: TextOverflow
                                            .ellipsis,
                                        style: AppTexto.metadato,
                                      ),
                                    ),
                                    Expanded(
                                      flex: 5,
                                      child:
                                          // F3-15: la barra se
                                          // normaliza contra el
                                          // MEJOR día, no contra el
                                          // total del período (que
                                          // las dejaba minúsculas).
                                          LinearProgressIndicator(
                                        value: _mejorDiaMonto > 0
                                            ? ((d['monto']
                                                        as double) /
                                                    _mejorDiaMonto)
                                                .clamp(
                                                    0.0, 1.0)
                                            : 0,
                                        minHeight: 8,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      flex: 3,
                                      child: Text(
                                        fmtMonto((d['monto']
                                                as num)
                                            .toDouble()),
                                        textAlign:
                                            TextAlign.right,
                                        overflow: TextOverflow
                                            .ellipsis,
                                        style: AppTexto.metadato,
                                      ),
                                    ),
                                  ],
                                ),
                                );
                              },
                            ),
                          ]),
                        // Cobros del período (idea 1)
                        _seccion(Icons.receipt_long_rounded, 'Cobros (${_cobros.length})',
                            [
                              if (_cobros.isEmpty)
                                Text(
                                    'Sin cobros en el período.',
                                    style: AppTexto.secundario.copyWith(color: AppColores
                                            .textoSecundario(context))),
                              // 1.49 (A9f-04): los cobros se
                              // construyen con constructor
                              // perezoso (antes, for ansioso:
                              // al pulsar «Ver todos» se
                              // construían TODOS los ListTile
                              // de golpe). Mismo contenido,
                              // orden y corte de 50.
                              ListView.builder(
                                shrinkWrap: true,
                                physics:
                                    const NeverScrollableScrollPhysics(),
                                itemCount: _verTodosCobros
                                    ? _cobros.length
                                    : (_cobros.length < 50
                                        ? _cobros.length
                                        : 50),
                                itemBuilder: (_, i) {
                                  final c = _cobros[i];
                                  return ListTile(
                                  dense: true,
                                  contentPadding:
                                      EdgeInsets.zero,
                                  title: Text(
                                      '${c['cliente_nombre']}',
                                      style: AppTexto.cuerpo),
                                  subtitle: Text(
                                      '${_etiquetaPeriodo(c)} · ${fmtFecha(c['fecha'])}',
                                      style: AppTexto.metadato),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                          '${fmtMonto((c['monto'] as num).toDouble())} CUP',
                                          style: AppTexto.secundario),
                                      Icon(
                                          Icons.chevron_right_rounded,
                                          size: 18,
                                          color: AppColores
                                              .textoSecundario(context)),
                                    ],
                                  ),
                                  onTap: () {
                                    final cid = c[
                                            'cliente_id']
                                        as int?;
                                    if (cid == null ||
                                        cid == 0) {
                                      // F2G-02 (118-10): nada de
                                      // retorno mudo.
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(const SnackBar(
                                              content: Text(
                                                  'Este cobro no tiene ficha de cliente que abrir.')));
                                      return;
                                    }
                                    Navigator.of(context)
                                        .push(
                                            RutaIron(
                                                builder: (_) =>
                                                    FichaScreen(
                                                        clienteId:
                                                            cid)));
                                  },
                                  );
                                },
                              ),
                              if (_cobros.length > 50)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    icon: Icon(_verTodosCobros
                                        ? Icons.expand_less_rounded
                                        : Icons.expand_more_rounded),
                                    label: Text(_verTodosCobros
                                        ? 'Ver menos'
                                        : 'Ver todos (${_cobros.length})'),
                                    onPressed: () => setState(() =>
                                        _verTodosCobros =
                                            !_verTodosCobros),
                                  ),
                                ),
                            ]),
                        // Inscripciones (idea 4)
                        _seccion(Icons.person_add_rounded, 'Inscripciones (${_inscripciones.length})',
                            [
                              if (_inscripciones.isEmpty)
                                Text(
                                    'Sin inscripciones en el período.',
                                    style: AppTexto.secundario.copyWith(color: AppColores
                                            .textoSecundario(context))),
                              // 1.49 (A9f-04): las inscripciones,
                              // también con constructor perezoso
                              // (mismo contenido y orden).
                              ListView.builder(
                                shrinkWrap: true,
                                physics:
                                    const NeverScrollableScrollPhysics(),
                                itemCount: _inscripciones.length,
                                itemBuilder: (_, i) {
                                  final ins = _inscripciones[i];
                                  return ListTile(
                                  dense: true,
                                  contentPadding:
                                      EdgeInsets.zero,
                                  title: Text(
                                      '${ins['nombre']}',
                                      style: AppTexto.cuerpo),
                                  subtitle: Text(
                                      fmtFecha(
                                          ins['fecha']),
                                      style: AppTexto.metadato),
                                  trailing: Icon(
                                      Icons.chevron_right_rounded,
                                      size: 18,
                                      color: AppColores
                                          .textoSecundario(context)),
                                  onTap: () {
                                    final cid = ins[
                                            'cliente_id']
                                        as int?;
                                    if (cid == null ||
                                        cid == 0) {
                                      // 1.50 (A9f-25): el mismo
                                      // aviso que «Cobros»
                                      // (F2G-02) — nada de
                                      // salida muda al tocar.
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(const SnackBar(
                                              content: Text(
                                                  'Esta inscripción no tiene ficha de cliente que abrir.')));
                                      return;
                                    }
                                    Navigator.of(context)
                                        .push(
                                            RutaIron(
                                                builder: (_) =>
                                                    FichaScreen(
                                                        clienteId:
                                                            cid)));
                                  },
                                  );
                                },
                              ),
                            ]),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _seccion(IconData icono, String titulo, List<Widget> hijos) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icono,
                    size: 18, color: AppColores.textoSecundario(context)),
                const SizedBox(width: 8),
                Text(titulo, style: AppTexto.subtitulo),
              ],
            ),
            const SizedBox(height: 8),
            ...hijos,
          ],
        ),
      ),
    );
  }

  Widget _tarjeta(
      String titulo, String cifra, String unidad, String subtitulo) {
    return Tarjeta(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titulo,
              style: AppTexto.minuscula.copyWith(
                  color: AppColores.textoSecundario(context))),
          const SizedBox(height: 4),
          // (1.36 H-B4 136-871) cifra y unidad separadas.
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                // F2G-02 (118-03): una cifra de dinero no se
                // recorta con elipsis: se adapta el tamaño.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(cifra, style: AppTexto.titulo),
                ),
              ),
              const SizedBox(width: 4),
              Text(unidad, style: AppTexto.metadato),
            ],
          ),
          Text(subtitulo,
              style: AppTexto.minuscula.copyWith(
                  color: AppColores.textoSecundario(context))),
        ],
      ),
    );
  }

  Widget _filaComparativa(
      String etiqueta, double anterior, double actual) {
    final dif = actual - anterior;
    final pct = anterior > 0 ? (dif / anterior * 100) : 0.0;
    final sube = dif >= 0;
    // (1.36 H-B4 136-871) sin período anterior comparable
    // no hay porcentaje: «Sin base» / «Nuevo».
    final sinBase = anterior <= 0;
    return Row(
      children: [
        Expanded(
            child: Text(etiqueta,
                style: AppTexto.secundario)),
        if (sinBase)
          Text(
            actual > 0 ? 'Nuevo' : 'Sin base',
            style: AppTexto.cuerpo.copyWith(
                color: AppColores.textoSecundario(context),
                fontWeight: FontWeight.bold),
          )
        else
          Text(
            '${sube ? '↑' : '↓'} ${pct.abs().toStringAsFixed(0)}%',
            style: AppTexto.cuerpo.copyWith(color: sube
                    ? AppColores.exito
                    : AppColores.error, fontWeight: FontWeight.bold),
          ),
        const SizedBox(width: 8),
        Text('${fmtMonto(anterior)} → ${fmtMonto(actual)}',
            style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
      ],
    );
  }

  /// Delegada en la función pública de negocio.dart (misma lógica).
  String _etiquetaPeriodo(Map<String, dynamic> c) =>
      etiquetaPeriodo(c);
}
