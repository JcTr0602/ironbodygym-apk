/// Papelera de reciclaje: clientes inactivos (2–3 meses sin ir).
/// Se pueden recuperar sin volver a inscribir desde cero.
///
/// Yunque 2.34 (D-1): recuperar (y eliminar definitivamente)
/// es SOLO del dueño — la op `cambiar_estado` es SOLO_ADMIN
/// en el servidor en modo estricto. Hasta esta pasada la
/// pantalla ofrecía «Recuperar» también al entrenador: su op
/// se rechazaba en silencio y el cliente seguía inactivo
/// (en «Recuperar y renovar» el pago SÍ entraba y el cliente
/// quedaba pagado pero inactivo). El entrenador ve la lista
/// pero sin acciones de estado.
library;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'dart:async';

import '../app_log.dart';
import '../errores_sync.dart';
import '../auth.dart';
import '../cliente_protegido.dart';
import '../clientes_cli.dart' hide clientePorId; // INTEGRACIÓN 1.48: se usa el clientePorId async de negocio.dart
import '../localdb.dart';
import '../negocio.dart';
import '../sync.dart';
import 'app_bar.dart';
import 'buscar.dart';
import 'componentes.dart';
import 'dialogo_pago.dart';
import 'diseno.dart';
import 'preview_cobro.dart';
import 'ficha.dart';

class PapeleraScreen extends StatefulWidget {
  const PapeleraScreen({super.key});
  @override
  State<PapeleraScreen> createState() => _PapeleraScreenState();
}

class _PapeleraScreenState extends State<PapeleraScreen> {
  List<Map<String, dynamic>> _res = [];
  // (136-802) triestado de carga con EstadoError y reintento.
  String? _errorCarga;
  // 1.39 (G7-04/G7-07, nº 47): carga en curso y contador de
  // generación — antes la primera carga pintaba «Papelera
  // vacía» antes de leer, un fallo con lista pintada no se
  // veía en ningún sitio y una respuesta vieja podía pintar
  // sobre la nueva.
  bool _cargando = true;
  int _genCarga = 0;
  final Set<int> _seleccionados = {};
  // Argón menos auditados MEDIO: candados de exclusión. Sin ellos,
  // un doble toque abría dos flujos solapados y encolaba dos ops
  // para el mismo cliente.
  final Set<int> _enCurso = {};
  bool _eliminando = false;
  StreamSubscription<SyncStatus>? _subSync;
  // v1.3.9 (Argón): búsqueda en tiempo real por nombre, carnet o teléfono.
  final TextEditingController _searchCtrl = TextEditingController();
  String _filtro = '';

  @override
  void initState() {
    super.initState();
    _cargar();
    // v1.3.5 (fix 2026-10-16): recargar cuando un ciclo de sync termina,
    // para que los tombstones aplicados se reflejen sin salir y entrar.
    _subSync = SyncEngine.instance.statusStream.listen((s) {
      if (!mounted) return;
      if (s.phase == SyncPhase.idle) _cargar();
    });
  }

  @override
  void dispose() {
    _subSync?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    // 1.39 (nº 47): cada carga nace con generación nueva; la
    // respuesta de una generación vieja no pinta sobre la
    // nueva, y el fallo de lectura se pinta (EstadoError o
    // banda sobre la lista), nunca como «vacía».
    final gen = ++_genCarga;
    if (mounted) setState(() => _cargando = true);
    // (136-802) el fallo de lectura se captura y se pinta.
    try {
      await _cargarDatos(gen);
    } catch (e) {
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted && gen == _genCarga) {
        setState(() {
          _errorCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
    }
  }

  Future<void> _cargarDatos(int gen) async {
    final r = await clientesInactivos();
    // v1.3.5 (fix 2026-10-16): filtro anti-zombie. Si un pull intermedio
    // re-inserta un cliente con op eliminar_cliente en vuelo ('pendiente'
    // o 'enviada'), no debe revivir ante los ojos del usuario.
    final zombies = await LocalDb.instance.clientesConBorradoEnVuelo();
    // Cliente protegido (2026-10-26, Protegido 2 H5): estar en la
    // papelera revela inactividad; un no-dueño no los ve aquí.
    final filtrados = r
        .where((c) =>
            !zombies.contains((c['id'] as int?) ?? 0) &&
            !esVistaProtegida(c))
        .toList();
    // Argón menos auditados MENOR: si un pull convierte a un
    // seleccionado en protegido o zombie, su id no debe sobrevivir
    // en _seleccionados hasta _eliminarDefinitivo.
    final idsValidos = filtrados
        .map((c) => (c['id'] as int?) ?? 0)
        .where((id) => id > 0)
        .toSet();
    if (mounted && gen == _genCarga) {
      setState(() {
        _res = filtrados;
        _errorCarga = null;
        _cargando = false;
        _seleccionados.retainWhere(idsValidos.contains);
      });
    }
  }

  /// Lote 1 Argón: validación compartida por _recuperar y
  /// _recuperarYRenovar, en la ACCIÓN (no solo al cargar la lista:
  /// el diálogo puede estar abierto mientras un sync cambia el
  /// estado). Devuelve el id válido o null (con aviso). Antes un id
  /// nulo encolaba una op a cliente_id 0.
  Future<int?> _idRecuperable(Map<String, dynamic> c) async {
    final id = (c['id'] as num?)?.toInt();
    if (id == null || id <= 0) {
      if (mounted) {
        mostrarSnack(context, 'No se pudo recuperar: a este cliente le falta su número de registro.', significado: SignificadoChip.error);
      }
      return null;
    }
    if (esVistaProtegida(c)) {
      if (mounted) {
        mostrarSnack(context, mensajeClienteProtegido, significado: SignificadoChip.alerta);
      }
      return null;
    }
    final zombies = await LocalDb.instance.clientesConBorradoEnVuelo();
    if (zombies.contains(id)) {
      if (mounted) {
        mostrarSnack(context, 'Este cliente tiene un borrado en curso; no se puede recuperar ahora.', significado: SignificadoChip.alerta);
      }
      return null;
    }
    // 1.39 (G7-03, nº 45): releer la fila VIVA del espejo — la
    // foto en memoria con la que se pintó la lista no manda.
    // Si un pull aplicó la lápida del servidor (o el cliente ya
    // se reactivó) con los diálogos abiertos, encolar
    // cambiar_estado (+ el pago de renovar) sobre ese id sería
    // operar sobre un cliente que ya no está en la Papelera.
    final viva = await clientePorId(id);
    if (!filaVivaSigueEnPapelera(viva)) {
      if (mounted) {
        mostrarSnack(context, 'Este cliente ya no está en la papelera: su ficha cambió mientras tanto. Se actualiza la lista.', significado: SignificadoChip.alerta);
        _cargar();
      }
      return null;
    }
    // 1.39 (G7-03, nº 45): un carnet duplicado ACTIVO rechaza
    // la recuperación con aviso — reactivar crearía dos fichas
    // activas con el mismo carnet y pisaría al titular.
    final carnetVivo = '${viva!['carnet'] ?? ''}';
    if (await hayOtroActivoConCarnet(id, carnetVivo)) {
      if (mounted) {
        mostrarSnack(context, 'Ya hay un cliente activo con el mismo carnet (${carnetVivo.trim()}): no se puede recuperar este sin duplicarlo. Revisa la ficha activa.', significado: SignificadoChip.alerta);
      }
      return null;
    }
    return id;
  }

  /// A10-14·o: la guarda de dueño de las recuperaciones,
  /// en un solo sitio (el texto del aviso es el mismo en
  /// recuperar y en recuperar-y-renovar).
  bool _guardiaDuenoRecuperacion() {
    if (!AuthService().isOwner) {
      mostrarSnack(context,
          'Recuperar clientes es solo del dueño.',
          significado: SignificadoChip.alerta);
      return false;
    }
    return true;
  }

  /// A10-14·o: el candado por cliente de las
  /// recuperaciones (G7-04): se toma AL ENTRAR, antes del
  /// primer diálogo, y se libera siempre al salir; si el
  /// cliente ya está en curso, el gesto se ignora.
  Future<void> _conCandadoRecuperacion(
      Map<String, dynamic> c, Future<void> Function() cuerpo) async {
    final idPre = (c['id'] as num?)?.toInt();
    var candado = false;
    if (idPre != null && idPre > 0) {
      if (!_enCurso.add(idPre)) return;
      candado = true;
      if (mounted) setState(() {});
    }
    try {
      await cuerpo();
    } finally {
      if (candado) {
        _enCurso.remove(idPre);
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _recuperar(Map<String, dynamic> c) async {
    // Yunque 2.34 (D-1): guarda de rol en la ACCIÓN (los
    // botones ya no se ofrecen a otros roles): cambiar_estado
    // es solo del dueño en el servidor.
    if (!_guardiaDuenoRecuperacion()) return;
    // 1.39 (G7-04, nº 47): el candado se toma AL ENTRAR, antes
    // del primer diálogo — antes se tomaba tras confirmar y
    // dos toques rápidos apilaban dos flujos completos (en
    // renovar: doble pago).
    await _conCandadoRecuperacion(c, () async {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Recuperar cliente',
        mensaje:
            '¿Reactivar a ${c['nombre']}? Volverá a aparecer en las listas.',
        aceptar: 'Recuperar',
        icono: Icons.restore_from_trash_rounded,
      );
      if (ok != true || !mounted) return;
      final id = await _idRecuperable(c);
      if (id == null || !mounted) return;
      // 1.39 (nº 47): un fallo al encolar se AVISA — antes el
      // try/finally sin catch lo dejaba escapar en silencio.
      try {
        await LocalDb.instance.queueOp(
          opUuid: const Uuid().v4(),
          tipo: 'cambiar_estado',
          payload: {'cliente_id': id, 'estado': 'activo'},
        );
      } catch (e) {
        AppLog.error('ui', 'papelera_recuperar_fallo', d: '$e');
        if (mounted) {
          mostrarSnack(context, 'No se pudo recuperar a ${c['nombre']}: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
        }
        return;
      }
      if (!mounted) return;
      mostrarSnack(context, '${c['nombre']} recuperado', significado: SignificadoChip.exito);
      _cargar();
      SyncEngine.instance.push();
    });
  }

  /// Recupera y de una vez registra la renovación (punto 30).
  Future<void> _recuperarYRenovar(Map<String, dynamic> c) async {
    // Yunque 2.34 (D-1): misma guarda que _recuperar — sin
    // ella, el pago entraba y el cliente quedaba pagado pero
    // INACTIVO (el cambiar_estado se rechazaba en silencio).
    if (!_guardiaDuenoRecuperacion()) return;
    // 1.39 (G7-04, nº 47): candado AL ENTRAR, antes del primer
    // diálogo (ver _recuperar): dos toques rápidos ya no pueden
    // apilar dos flujos de renovación con doble pago.
    await _conCandadoRecuperacion(c, () async {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Recuperar y renovar',
        mensaje:
            '¿Reactivar a ${c['nombre']} y registrar su pago ahora?',
        aceptar: 'Continuar',
        icono: Icons.autorenew_rounded,
      );
      if (ok != true || !mounted) return;
      // P2#3-parte: Casa nunca paga: bloquear ANTES de pagoDialogo
      // (pagoDialogo también lo defiende, pero el bloqueo aquí evita
      // abrir el diálogo a una Casa recuperada).
      if (await mostrarBloqueoCasa(context, c)) return;
      if (!mounted) return;
      // Lote 1 Argón: ANTES se encolaba cambiar_estado y después se
      // abría el pago; al cancelar, el cliente quedaba activo sin pago
      // (y el siguiente _cargar lo seguía mostrando en la papelera,
      // invitando a un segundo cambiar_estado duplicado). Ahora el pago
      // va primero y sin payload NO se encola nada.
      final payload =
          await pagoDialogo(context, {...c, 'estado': 'activo'});
      if (payload == null || !mounted) {
        _cargar();
        return;
      }
      // P2#3-parte: un cobro del dueño en efectivo ya está entregado
      // (no suma al pendiente a entregar); el entrenador lo deja en
      // pendiente como siempre. 1.23 (Delta Argón 5ª#1): la marca
      // ya nace dentro de pagoDialogo; no se repite aquí.
      // DECISIÓN Jc 2026-10-30 (delega «decide lo mejor»): se
      // queda el DialogoApp.confirmar previo y NO se cablea
      // cobrarConPreviewYRecibo aquí. El preview es UI y no
      // puede correr dentro de la transacción única de abajo;
      // partir el helper obligaría a ordenar la actualización
      // optimista del espejo dentro/fuera del txn (riesgo de
      // bloqueo sqflite: nunca leer por LocalDb.instance.db
      // dentro de un callback transaction) y abriría un
      // estado nuevo: deshacer el pago tras recuperar
      // dejaría al cliente activo sin pago. Ganancia
      // cosmética en un flujo de admin ocasional; la
      // atomicidad Lote 1 (cambiar_estado + pago_mensual
      // juntos o ninguno) no se toca.
      // Revalidar tras el diálogo (mismo criterio que _recuperar).
      final id = await _idRecuperable(c);
      if (id == null || !mounted) return;
      // 1.39 (nº 47): un fallo al encolar la transacción se
      // AVISA — antes el try/finally sin catch lo dejaba escapar
      // en silencio y el pago parecía hecho sin estarlo.
      try {
        // Lote 1 Argón: ambas ops en UNA transacción local (queueOp
        // acepta txn y su actualización optimista corre sobre el mismo
        // executor): si el proceso muere entre ambas, no queda ninguna.
        final db = await LocalDb.instance.db;
        // YS-5: el uuid del pago nace en variable para poder
        // firmar la procedencia del vencimiento optimista.
        final opUuidPago = const Uuid().v4();
        await db.transaction((txn) async {
          await LocalDb.instance.queueOp(
            opUuid: const Uuid().v4(),
            tipo: 'cambiar_estado',
            payload: {'cliente_id': id, 'estado': 'activo'},
            txn: txn,
          );
          // H13 (revisión de Argón al Yunque de Sync): el
          // contrato de reversión exige 'pagado_hasta_anterior'
          // en el payload del pago — la inyecta el preview en
          // su flujo, pero este NO pasa por el preview y
          // pagoDialogo no la trae: sin ella, si este
          // pago_mensual se rechaza, la reversión sale por su
          // guarda sin tocar nada y el vencimiento falso queda
          // pegado, con el sello de procedencia huérfano. Se
          // lee el valor previo DENTRO de esta transacción,
          // antes de pintar el nuevo.
          final pagadoHastaAnterior =
              await LocalDb.instance.pagadoHastaEspejoEn(txn, id);
          final payloadPago = Map<String, dynamic>.from(payload)
            ..['pagado_hasta_anterior'] = pagadoHastaAnterior;
          await LocalDb.instance.queueOp(
            opUuid: opUuidPago,
            tipo: 'pago_mensual',
            payload: payloadPago,
            txn: txn,
          );
          // 1.23 (Delta Argón 3ª#2): reflejo optimista del nuevo
          // vencimiento en el espejo, sobre el MISMO executor. Sin
          // esto, el cliente renovado desde la papelera seguía
          // figurando vencido en Buscar/ficha (y en la bandeja de
          // avisos) hasta que bajara el pull, porque este flujo no
          // pasa por el preview que sí actualiza el espejo.
          final nuevoHasta = payload['pagado_hasta'] as String?;
          if (nuevoHasta != null && nuevoHasta.isNotEmpty) {
            await LocalDb.instance
                .updateMirrorPagadoHasta(id, nuevoHasta, txn: txn);
            // YS-5: procedencia del pintado, en la misma
            // transacción que la op y el espejo.
            await LocalDb.instance
                .registrarProcedenciaPagoEn(txn, id, opUuidPago);
          }
        });
        if (!mounted) return;
        mostrarSnack(context, '${c['nombre']} renovado', significado: SignificadoChip.exito);
        _cargar();
        SyncEngine.instance.push();
      } catch (e) {
        AppLog.error('ui', 'papelera_renovar_fallo', d: '$e');
        if (mounted) {
          mostrarSnack(context, 'No se pudo renovar a ${c['nombre']}: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
        }
      }
    });
  }

  /// Elimina definitivamente los seleccionados (solo dueño, v1.0.7).
  /// Requiere doble confirmación.
  Future<void> _eliminarDefinitivo() async {
    // Lote 1 Argón: defensa en profundidad (el botón ya es solo-dueño).
    if (!AuthService().isOwner) return;
    // Argón menos auditados MENOR: un id nulo llegaba como 0 a
    // _seleccionados; se depura antes de cualquier uso.
    _seleccionados.removeWhere((id) => id <= 0);
    if (_seleccionados.isEmpty) return;
    // Argón menos auditados MEDIO: candado de exclusión. Sin él, un
    // doble toque abría dos flujos solapados y encolaba dos
    // eliminar_cliente para los mismos clientes.
    if (_eliminando) return;
    _eliminando = true;
    // 1.39 (G7-05, nº 46): la lista de ids se CONGELA al abrir
    // el diálogo. _seleccionados es un Set vivo: el listener de
    // sync de esta pantalla lo poda con retainWhere durante las
    // esperas de los diálogos, e iterarlo en los bucles de
    // abajo abortaba con error de concurrencia a mitad del
    // borrado definitivo.
    final idsCongelados = List<int>.of(_seleccionados);
    try {
      await _eliminarDefinitivoConfirmado(idsCongelados);
    } finally {
      _eliminando = false;
    }
  }

  Future<void> _eliminarDefinitivoConfirmado(List<int> ids) async {
    // P-GES-44: la confirmación nombra a todos (o cuenta con
    // honestidad) y cuenta los ocultos por el filtro.
    final visibles = _filtrarInactivos(_res);
    final idsVisibles = {
      for (final c in visibles) (c['id'] as int?) ?? 0
    };
    final nombres = textoConfirmacionPapelera(
      nombresVisibles: [
        for (final c in visibles)
          if (ids.contains((c['id'] as int?) ?? 0)) '${c['nombre'] ?? ''}',
      ],
      ocultosPorFiltro: ids.where((id) => !idsVisibles.contains(id)).length,
    );
    // Primera confirmación
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Eliminar definitivamente',
      mensaje: '¿Borrar PARA SIEMPRE? $nombres\n\n'
          'Esta acción no se puede deshacer. Solo el dueño puede hacerlo.',
      aceptar: 'Eliminar para siempre',
      icono: Icons.delete_forever_rounded,
      peligro: true,
    );
    if (ok != true || !mounted) return;
    // Segunda confirmación
    final ok2 = await DialogoApp.confirmar(
      context,
      titulo: '¿Seguro?',
      mensaje:
          'Última oportunidad. Los datos se borrarán permanentemente.',
      aceptar: 'Sí, eliminar',
      icono: Icons.warning_amber_rounded,
      peligro: true,
    );
    if (ok2 != true || !mounted) return;
    // v1.8.0: elección de modo (todo | conservando estadísticas),
    // la misma de la ficha. El aviso de fiado agrega las deudas
    // de los seleccionados (candado 3: al conservar se dan por
    // incobrables).
    String? avisoFiado;
    // 1.39 (G7-05, nº 46): si la lectura de fiados FALLA, no se
    // sigue como «sin deuda»: el aviso de deuda no comprobada
    // viaja al diálogo de modo y el dueño decide sabiéndolo.
    var deudaNoComprobada = false;
    try {
      // A10-10·o: los fiados de los seleccionados se leen en
      // paralelo (antes un await por cliente); la suma y el
      // fallo global (deuda no comprobada) son los mismos.
      // La transacción de borrado de abajo NO se paraleliza:
      // itera la lista congelada sobre el mismo executor.
      final fiados = await Future.wait([
        for (final id in ids)
          LocalDb.instance.fiadoPendienteDeCliente(id),
      ]);
      var cup = 0.0, usd = 0.0;
      for (final f in fiados) {
        cup += f['CUP'] ?? 0;
        usd += f['USD'] ?? 0;
      }
      final partes = <String>[
        if (cup > 0) '${fmtMonto(cup)} CUP',
        if (usd > 0) '${fmtMonto(usd)} USD',
      ];
      if (partes.isNotEmpty) {
        avisoFiado = '⚠️ Hay fiados pendientes por '
            '${partes.join(' y ')}: al eliminar conservando, las '
            'deudas se darán por incobrables.';
      }
    } catch (e) {
      AppLog.error('ui', 'papelera_fiados_fallo', d: '$e');
      deudaNoComprobada = true;
    }
    if (deudaNoComprobada) {
      avisoFiado = '⚠️ No se pudo comprobar si estos clientes '
          'tienen fiados pendientes: la lectura de deudas falló. '
          'Si eliminas conservando, una deuda no vista se daría '
          'por incobrable sin avisar.';
    }
    if (!mounted) return;
    final modo = await elegirModoEliminacion(
      context,
      titulo: '¿Cómo eliminar?',
      avisoFiado: avisoFiado,
    );
    if (modo == null || !mounted) return;
    // A10-21·o: los ids se congelaron al abrir la
    // confirmación, pero el borrado REVALIDA cada fila viva
    // (como _idRecuperable): si un sync reactivó al cliente
    // mientras los diálogos estaban abiertos, NO se encola
    // su eliminar_cliente.
    final idsVivos = <int>[];
    var saltados = 0;
    for (final id in ids) {
      final viva = await clientePorId(id);
      if (filaVivaSigueEnPapelera(viva)) {
        idsVivos.add(id);
      } else {
        saltados++;
      }
    }
    if (idsVivos.isEmpty) {
      if (mounted) {
        mostrarSnack(context,
            'Ninguno de los seleccionados sigue en la papelera: su ficha cambió mientras tanto. Se actualiza la lista.',
            significado: SignificadoChip.alerta);
        _cargar();
      }
      return;
    }
    if (saltados > 0 && mounted) {
      mostrarSnack(context,
          '$saltados cliente(s) ya no están en la papelera y no se eliminarán.',
          significado: SignificadoChip.alerta);
    }
    // v1.3.5 (fix 2026-10-16): borrado optimista atómico. Se encola la op
    // y se borra el espejo local en la MISMA transacción: la UI refleja
    // el borrado de inmediato sin esperar el viaje
    // push → servidor → puente → Supabase → pull (varios minutos).
    // Los pagos NO se tocan en local: los borra el servidor y bajan por
    // sus tombstones (si la op se rechazara, el pull no restauraría
    // pagos borrados localmente porque su sync_seq no cambió).
    // v1.8.0: en modo 'conservar' NO se borra el espejo: la fila
    // queda como cáscara local (estado='eliminado', fuera de
    // todas las listas) hasta que el pull traiga la anonimizada.
    // El marcado va DENTRO de la misma transacción del encolado
    // (corrección del panel): antes iba en un segundo paso y una
    // muerte del proceso entre ambos dejaba la op encolada con
    // la persona visible, igual que en la ficha.
    final db = await LocalDb.instance.db;
    // 1.39 (nº 46 + nº 47): la transacción itera la lista
    // CONGELADA y un fallo se avisa en pantalla — antes no
    // había try/catch alrededor y el error escapaba en
    // silencio a mitad del borrado.
    try {
    await db.transaction((txn) async {
      for (final id in idsVivos) {
        await LocalDb.instance.queueOp(
          opUuid: const Uuid().v4(),
          tipo: 'eliminar_cliente',
          payload:
              payloadOpEliminarCliente(clienteId: id, modo: modo),
          txn: txn,
        );
        if (modo == 'todo') {
          await LocalDb.instance.deleteMirror('clientes', id, txn: txn);
        }
        if (modo == 'conservar') {
          await LocalDb.instance
              .updateMirrorEstado(id, 'eliminado', txn: txn);
        }
      }
    });
    } catch (e) {
      AppLog.error('ui', 'papelera_eliminar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudo eliminar: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
      }
      return;
    }
    if (!mounted) return;
    mostrarSnack(context, modo == 'conservar'
            ? '${ids.length} eliminados conservando '
                'estadísticas'
            : '${ids.length} eliminados definitivamente', significado: SignificadoChip.exito);
    setState(() => _seleccionados.clear());
    _cargar();
    SyncEngine.instance.push();
  }

  /// A10-13·o: el patrón de espacios/guiones del filtro se
  /// compila una vez (antes nacía por cliente y por tecla).
  static final RegExp _reEspaciosGuiones = RegExp(r'[\s\-]');

  static String _sinEspaciosPapelera(String v) =>
      v.replaceAll(_reEspaciosGuiones, '');

  /// v1.3.9 (Argón): normaliza texto quitando tildes para búsqueda flexible.
  String _normalizar(String? input) {
    if (input == null || input.isEmpty) return '';
    return input
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ñ', 'n')
        .trim();
  }

  /// A10-08·o: el filtrado se cachea por (lista, filtro):
  /// el build ya no re-normaliza a todos los inactivos en
  /// cada repintado con la misma entrada.
  List<Map<String, dynamic>>? _filtroBase;
  String? _filtroTexto;
  List<Map<String, dynamic>>? _filtroCache;

  List<Map<String, dynamic>> _filtrarInactivosCache(
      List<Map<String, dynamic>> inactivos) {
    if (_filtroCache != null &&
        identical(_filtroBase, inactivos) &&
        _filtroTexto == _filtro) {
      return _filtroCache!;
    }
    final r = _filtrarInactivos(inactivos);
    _filtroBase = inactivos;
    _filtroTexto = _filtro;
    _filtroCache = r;
    return r;
  }

  /// v1.3.9 (Argón): filtra inactivos por nombre, carnet o teléfono.
  /// 1.40 (Papelera, pieza 10): también por la columna `movil`,
  /// normalizada igual que `telefono` — un cliente cuyo número
  /// vive solo en `movil` no aparecía al buscarlo (espejo de lo
  /// que ya hacen posiblesDuplicados y el bot).
  List<Map<String, dynamic>> _filtrarInactivos(
      List<Map<String, dynamic>> inactivos) {
    final q = _normalizar(_filtro);
    if (q.isEmpty) return inactivos;
    final qNumerico = _sinEspaciosPapelera(q);
    return inactivos.where((c) {
      final nombre = _normalizar(c['nombre']?.toString());
      final carnet = _sinEspaciosPapelera(_normalizar(
          c['carnet']?.toString() ?? c['ci']?.toString()));
      final telefono =
          _sinEspaciosPapelera(_normalizar(c['telefono']?.toString()));
      final movil =
          _sinEspaciosPapelera(_normalizar(c['movil']?.toString()));
      return nombre.contains(q) ||
          (qNumerico.isNotEmpty && carnet.contains(qNumerico)) ||
          (qNumerico.isNotEmpty && telefono.contains(qNumerico)) ||
          (qNumerico.isNotEmpty && movil.contains(qNumerico));
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final esDueno = AuthService().isOwner;
    // v1.3.9 (Argón): lista filtrada en tiempo real.
    final listaFiltrada = _filtrarInactivosCache(_res);
    return Scaffold(
      appBar: appBarIron(
        'Papelera',
        acciones: _seleccionados.isNotEmpty
            ? [
                TextButton(
                  onPressed: () =>
                      setState(() => _seleccionados.clear()),
                  // Hereda el blanco del AppBarTheme (oscuro en ambos temas).
                  child: const Text('Limpiar'),
                ),
              ]
            : null,
      ),
      body: Column(
        children: [
          // SL-9 (G09-5): fuera la banda de sync repetida — la
          // sync se dice una sola vez, en la cabecera de la app.
          // F2G-24 (127-10): intro y buscador solo existen
          // cuando hay lista que buscar.
          if (_res.isNotEmpty || _filtro.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(AppEspacio.md),
            child: Text(
              'Clientes inactivos. Al recuperarlos no hay que inscribirlos de nuevo.',
              style: AppTexto.secundario.copyWith(
                  color:
                      AppColores.textoSecundario(context)),
              textAlign: TextAlign.center,
            ),
          ),
          // 1.51 (Pieza B): pista discreta de descubribilidad
          // del borrado definitivo — sin selección, «Eliminar»
          // no existe en pantalla y no había forma de saber
          // que nace al marcar una casilla (campo de Jc,
          // 2026-12-15 14:23). Una línea bajo la cabecera,
          // solo para el dueño y solo sin selección: ningún
          // botón permanente compite con Recuperar/Renovar.
          if (esDueno && _seleccionados.isEmpty && _res.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_box_outline_blank_rounded,
                      size: 14,
                      color: AppColores.textoSecundario(context)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Para eliminar para siempre, marca la casilla de un cliente: ahí aparece «Eliminar».',
                      style: AppTexto.minuscula.copyWith(
                          color:
                              AppColores.textoSecundario(context)),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          // 1.36 H-B3 (136-850): para quien no es dueño se
          // DICE que las acciones son del dueño (antes la
          // pantalla solo las escondía, sin explicación).
          if (!esDueno)
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.lock_rounded,
                      size: 16,
                      color: AppColores.textoSecundario(context)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      // F2G-24 (127-11): la razón de rol con peso
                      // de aviso, no en el texto más débil.
                      'Recuperar, renovar y eliminar son acciones del dueño.',
                      style: AppTexto.secundario
                          .copyWith(fontWeight: FontWeight.w600),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          // v1.3.9 (Argón): buscador en tiempo real.
          if (_res.isNotEmpty || _filtro.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (val) => setState(() => _filtro = val),
              decoration: InputDecoration(
                hintText: 'Buscar por nombre, carnet o teléfono...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _filtro.isNotEmpty
                    ? IconButton(
                        tooltip: 'Limpiar búsqueda',
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _filtro = '');
                        },
                      )
                    : null,
                filled: true,
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.lg, vertical: AppEspacio.md),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadio.md),
                ),
              ),
            ),
          ),
          if (_seleccionados.isNotEmpty)
            Container(
              color: AppColores.naranja
                  .withValues(alpha: 0.12),
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.lg,
                  vertical: AppEspacio.sm),
              // 1.51 (Pieza B de campo, diagnóstico confirmado
              // con las capturas de Jc de las 14:16/14:33): la
              // barra era un Row con la columna de textos SIN
              // Expanded + Spacer + dos botones — a 360/384 dp
              // la pista larga desbordaba el Row y
              // «Seleccionar todo» y «Eliminar» quedaban
              // FUERA de pantalla a la derecha: el botón
              // existía pero era inalcanzable. Ahora la barra
              // es una columna: contador + «Seleccionar todo»
              // en la primera línea (el contador en Expanded),
              // la pista en su propia línea a ancho completo y
              // «Eliminar» en su línea, siempre visible.
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                            '${_seleccionados.length} seleccionados',
                            style: AppTexto.subtitulo),
                      ),
                      // 1.36 H-B3 (136-850): «Seleccionar todo»
                      // lo filtrado, dentro de la banda del modo
                      // selección (la salida ya existe: «Limpiar»
                      // en el appBar).
                      if (esDueno)
                        TextButton(
                          onPressed: () => setState(() =>
                              _seleccionados.addAll(listaFiltrada
                                  .map((c) => (c['id'] as int?) ?? 0)
                                  .where((id) => id > 0))),
                          child: const Text('Seleccionar todo'),
                        ),
                    ],
                  ),
                  // F2G-24 (127-04): el modo se anuncia —
                  // el toque ahora selecciona, no abre ficha.
                  Text(
                    'Modo selección: tocar una fila la selecciona. «Limpiar» sale del modo.',
                    style: AppTexto.minuscula.copyWith(
                        color:
                            AppColores.textoSecundario(context)),
                  ),
                  if (esDueno) ...[
                    const SizedBox(height: AppEspacio.sm),
                    Align(
                      alignment: Alignment.centerRight,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.delete_forever_rounded,
                            size: 18),
                        label: const Text('Eliminar'),
                        style: ElevatedButton.styleFrom(
                            backgroundColor:
                                AppColores.error,
                            foregroundColor: Colors.white),
                        onPressed: _eliminarDefinitivo,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          // 1.39 (nº 47): el fallo de una RECARGA con lista ya
          // pintada se ve y se puede reintentar — antes
          // _errorCarga se asignaba y no se pintaba en ningún
          // sitio, y la lista vieja parecía la verdad.
          if (_errorCarga != null && _res.isNotEmpty)
            Container(
              color: AppColores.error.withValues(alpha: 0.12),
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'No se pudo actualizar la lista: $_errorCarga',
                      style: AppTexto.metadato,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() => _errorCarga = null);
                      _cargar();
                    },
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _cargando && _res.isEmpty
                // 1.39 (nº 47): estado de carga SIN animación
                // infinita (un spinner perpetuo además rompe
                // los pumpAndSettle de la suite): texto honesto
                // de «cargando» en vez de «vacía».
                ? const EstadoVacio(
                    icono: Icons.hourglass_empty_rounded,
                    titulo: 'Cargando la papelera…',
                  )
                : _errorCarga != null && _res.isEmpty
                ? EstadoError(
                    titulo: 'No se pudo cargar la papelera',
                    detalle: _errorCarga,
                    onReintentar: () {
                      setState(() => _errorCarga = null);
                      _cargar();
                    },
                  )
                : _res.isEmpty
                    ? const EstadoVacio(
                        ilustracion: 'assets/vacio_papelera.webp',
                        icono: Icons.delete_outline_rounded,
                        titulo: 'Papelera vacía',
                        subtitulo:
                            'Aquí aparecen los clientes que marques como inactivos; podrás recuperarlos cuando quieras.',
                      )
                : listaFiltrada.isEmpty
                    ? EstadoVacio(
                        icono: Icons.search_off_rounded,
                        titulo:
                            'No se encontraron clientes inactivos para «$_filtro».',
                        // 1.36 H-B3 (136-850): salida directa
                        // del vacío con búsqueda.
                        textoAccion: 'Quitar búsqueda',
                        onAccion: () {
                          _searchCtrl.clear();
                          setState(() => _filtro = '');
                        },
                      )
                    : RefrescoIron(
                        // P-7: regla de Jc (refrescoGeneralIron).
                        onRefresh: () =>
                            refrescoGeneralIron(releer: _cargar),
                        child: ListView.builder(
                          itemCount: listaFiltrada.length,
                          itemBuilder: (ctx, i) {
                            final c = listaFiltrada[i];
                        final id = (c['id'] as int?) ?? 0;
                        final seleccionado =
                            _seleccionados.contains(id);
                        return FilaCliente(
                          cliente: c,
                          // 1.51 (Pieza B de campo): las
                          // acciones de la fila bajan a una
                          // segunda línea bajo el nombre —
                          // en la misma fila aplastaban el
                          // nombre a ~8 dp a 360/384 dp y el
                          // badge salía como píldora vacía.
                          accionesAbajo: true,
                          onTap: () {
                            // F2G-24 (127-08): «Trabajando…»
                            // deshabilita la fila ENTERA.
                            if (_enCurso.contains(id)) return;
                            // Toque simple: abre ficha. Toque con selección activa: alterna.
                            if (_seleccionados.isNotEmpty) {
                              setState(() {
                                if (seleccionado) {
                                  _seleccionados.remove(id);
                                } else {
                                  _seleccionados.add(id);
                                }
                              });
                            } else {
                              Navigator.of(context).push(
                                  RutaIron(
                                      builder: (_) =>
                                          FichaScreen(clienteId: id)));
                            }
                          },
                          // Lote 1 Argón: la selección múltiple es
                          // solo-dueño (el entrenador no tiene acciones
                          // en lote y el toque simple dejaba de abrir
                          // la ficha con algo seleccionado).
                          onLongPress: esDueno && !_enCurso.contains(id)
                              ? () {
                            // Mantener presionado inicia la selección múltiple
                            setState(() {
                              if (seleccionado) {
                                _seleccionados.remove(id);
                              } else {
                                _seleccionados.add(id);
                              }
                            });
                          }
                              : null,
                          leading: esDueno
                              ? Checkbox(
                            value: seleccionado,
                            onChanged: (v) {
                              setState(() {
                                if (v == true) {
                                  _seleccionados.add(id);
                                } else {
                                  _seleccionados.remove(id);
                                }
                              });
                            },
                          ) : null,
                          // Yunque 2.34 (D-1): las acciones de
                          // estado solo se ofrecen al dueño
                          // (cambiar_estado es SOLO_ADMIN en
                          // el servidor).
                          trailing: esDueno
                              ? _enCurso.contains(id)
                                  // 1.36 H-B3 (136-849): con
                                  // una operación en curso la
                                  // fila muestra su estado y
                                  // los botones quedan fuera
                                  // (antes se podía re-tocar
                                  // recuperar/renovar/eliminar
                                  // a ciegas).
                                  ? const Row(
                                      mainAxisSize:
                                          MainAxisSize.min,
                                      children: [
                                        // 1.39 (nº 47): icono
                                        // ESTÁTICO en vez del
                                        // spinner infinito —
                                        // con el candado al
                                        // entrar, la fila pasa
                                        // a «Trabajando…» con
                                        // el diálogo abierto y
                                        // una animación perpetua
                                        // detrás del modal no
                                        // aporta y rompe los
                                        // asentamientos de la
                                        // suite (pumpAndSettle).
                                        Icon(
                                            Icons
                                                .hourglass_top_rounded,
                                            size: 16),
                                        SizedBox(width: 8),
                                        Text('Trabajando…'),
                                      ],
                                    )
                                  : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.center,
                                  children: [
                                    // F5-25: la acción de
                                    // recuperar era el único
                                    // botón de la fila sin
                                    // texto ni tooltip: ahora
                                    // se lee «Recuperar».
                                    // Jornada 2 de la 1.34: las
                                    // dos acciones van APILADAS
                                    // y compactas — en fila, a
                                    // 360 dp con texto 1.3,
                                    // sumaban ~217 dp junto al
                                    // checkbox y la foto y la
                                    // fila desbordaba 16 px por
                                    // la derecha.
                                    // F2G-24 (127-07): Recuperar es
                                    // la acción principal de la fila
                                    // y pesa como tal (botón tonal
                                    // relleno, no terciario).
                                    FilledButton.tonalIcon(
                                      icon: const Icon(
                                          Icons
                                              .restore_from_trash_rounded,
                                          size: 18),
                                      label: const Text('Recuperar'),
                                      style: FilledButton.styleFrom(
                                        padding: const EdgeInsets
                                            .symmetric(
                                                horizontal: 8,
                                                vertical: 2),
                                        // 1.40 (Papelera, pieza
                                        // 10): suelo táctil de la
                                        // casa — 48 dp de alto
                                        // efectivo (antes ~28 dp
                                        // con shrinkWrap).
                                        minimumSize:
                                            const Size(0, 48),
                                        tapTargetSize:
                                            MaterialTapTargetSize
                                                .padded,
                                      ),
                                      onPressed: () =>
                                          _recuperar(c),
                                    ),
                                    // DES-PR-10 (aprobada por
                                    // Jc 2026-11-21): «Renovar»
                                    // sale del trailing — vive
                                    // en el menú de la fila
                                    // (⋮ junto a Recuperar);
                                    // «Recuperar» queda como
                                    // ÚNICA acción visible y el
                                    // nombre respira a 360 dp.
                                    // F2G-24 (127-01): «Recuperar y
                                    // renovar» es una acción VISIBLE
                                    // que abre el flujo completo de
                                    // cobro — no vive escondida en un
                                    // menú de un solo ítem.
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        minimumSize:
                                            const Size(0, 48),
                                        tapTargetSize:
                                            MaterialTapTargetSize
                                                .padded,
                                      ),
                                      onPressed: () =>
                                          _recuperarYRenovar(c),
                                      child: const Text('Renovar'),
                                    ),
                                  ],
                                )
                              : null,
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
