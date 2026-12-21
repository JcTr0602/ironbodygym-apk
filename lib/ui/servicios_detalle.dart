import 'package:flutter/material.dart';

import '../app_log.dart';
import '../estadisticas_servicios.dart';
import '../localdb.dart';
import '../negocio.dart' show fmtMonto, fmtFecha;
import '../servicios.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'hoja_accion.dart';

/// 1.31 (Oleada de Mejoras · Día): el detalle de una venta de
/// Servicios y su reversión viven UNA sola vez aquí y los usan
/// «Ventas de hoy» y el Historial. Antes el Historial era solo
/// lectura (ni abría el detalle) y revertir una venta de otro
/// día no tenía camino en toda la app (G-1); el detalle, además,
/// pintaba al comprador como una fila más entre Hora y Pomo
/// (G-2): ahora el monto manda arriba y el cliente es el
/// protagonista, como pidió Jc.

/// (1.30 D3, UI130-15) Hoja de «Salida sin venta»: HojaAccion
/// con estado propio, dueña de sus controladores (dispose
/// al cerrar). Devuelve (motivo, dosis, nota) ya validado;
/// null si se cancela. Nace como hoja: era uno de los dos
/// diálogos excluidos a propósito de la oleada 7.
/// SL-7 (G06-2): es LA ÚNICA superficie de salida sin venta
/// — la comparten Vender (Servicios) e Inventario (Admin);
/// el diálogo propio que Inventario tenía desaparece.
class HojaSalidaSinVenta extends StatefulWidget {
  final bool esDueno;
  // 20×20 T5 · m078-01/m084-01: la hoja conoce el pomo
  // y su saldo: la dosis se valida contra ESE stock
  // dentro de la hoja, no tras cerrarla contra otro
  // pomo o sin tope. Null = sin tope conocido (el
  // llamador no lo tenía).
  final int? saldoDisponible;
  const HojaSalidaSinVenta(
      {super.key, required this.esDueno, this.saldoDisponible});

  @override
  State<HojaSalidaSinVenta> createState() =>
      _HojaSalidaSinVentaState();
}

class _HojaSalidaSinVentaState extends State<HojaSalidaSinVenta> {
  var _motivo = 'merma';
  // 1.26 (BAJA): error de validación DENTRO de la hoja
  // (antes «Registrar» cerraba y validaba después: lo
  // tecleado se perdía con el aviso de error).
  String? _errorDosis;
  final _dosisCtrl = TextEditingController(text: '1');
  final _notaCtrl = TextEditingController();

  @override
  void dispose() {
    _dosisCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  void _registrar() {
    // 1.26 (BAJA): validar sin cerrar la hoja.
    final d = int.tryParse(_dosisCtrl.text.trim());
    if (d == null || d <= 0) {
      setState(() =>
          _errorDosis = 'Escribe cuántas dosis salen (1 o más).');
      return;
    }
    // 20×20 T5 · m084-01: contra el saldo del pomo
    // tocado, dentro de la hoja y sin perder lo escrito.
    final saldo = widget.saldoDisponible;
    if (saldo != null && d > saldo) {
      setState(() => _errorDosis = saldo <= 0
          ? 'Este pomo no tiene dosis: no puede salir ninguna.'
          : 'Solo quedan $saldo dosis en este pomo.');
      return;
    }
    final nota = _notaCtrl.text.trim();
    Navigator.pop(context, (
      motivo: _motivo,
      dosis: d,
      nota: nota.isEmpty ? null : nota,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return HojaAccion(
      titulo: 'Salida sin venta',
      icono: Icons.outbox_rounded,
      cuerpo: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectorIronForm<String>(
            valorInicial: _motivo,
            etiqueta: 'Motivo',
            opciones: [
              const OpcionSelector('merma', 'Merma / rotura'),
              if (widget.esDueno) ...[
                const OpcionSelector(
                    'cortesia', 'Cortesía (solo dueño)'),
                const OpcionSelector('consumo_staff',
                    'Consumo del staff (solo dueño)'),
                const OpcionSelector(
                    'ajuste', 'Ajuste (solo dueño)'),
              ],
            ],
            alCambiar: (v) =>
                setState(() => _motivo = v ?? 'merma'),
          ),
          const SizedBox(height: AppEspacio.md),
          CampoCantidad(
            controller: _dosisCtrl,
            etiqueta: 'Dosis',
            errorText: _errorDosis,
            onChanged: (_) {
              if (_errorDosis != null) {
                setState(() => _errorDosis = null);
              }
            },
          ),
          const SizedBox(height: AppEspacio.md),
          CampoTexto(
            controller: _notaCtrl,
            etiqueta: 'Nota (opcional)',
          ),
        ],
      ),
      pie: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
          ),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: BotonPrimario(
              texto: 'Registrar',
              icono: Icons.check_rounded,
              onPressed: _registrar,
            ),
          ),
        ],
      ),
    );
  }
}

/// Hoja de «Revertir venta» (nació en Servicios en la 1.30 D3):
/// HojaAccion con estado propio, dueña de su controlador.
/// Devuelve (motivo, polvoPerdido) ya validado; null si se
/// cancela. Los guardarraíles se comprueban ANTES, en
/// [revertirVentaServicioUI].
class HojaRevertirVenta extends StatefulWidget {
  final Map<String, dynamic> venta;
  final bool esDueno;
  const HojaRevertirVenta(
      {super.key, required this.venta, required this.esDueno});

  @override
  State<HojaRevertirVenta> createState() => _HojaRevertirVentaState();
}

class _HojaRevertirVentaState extends State<HojaRevertirVenta> {
  final _motivoCtrl = TextEditingController();
  var _polvoPerdido = false;
  String? _errorMotivo;

  @override
  void dispose() {
    _motivoCtrl.dispose();
    super.dispose();
  }

  void _revertir() {
    if (_motivoCtrl.text.trim().isEmpty) {
      setState(() =>
          _errorMotivo = 'Escribe el motivo de la reversión');
      return;
    }
    Navigator.pop(context, (
      motivo: _motivoCtrl.text.trim(),
      polvoPerdido: _polvoPerdido,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.venta;
    // La comisión de la hoja es la real de la fila (la
    // configurable; puede ser 0 para el dueño, el agua o la
    // Casa), no un texto fijo.
    final com = (v['comision_monto'] as num?)?.toDouble() ??
        ((v['comision_unitaria'] as num?)?.toDouble() ?? 0) *
            ((v['cantidad'] as num?)?.toInt() ?? 0);
    return HojaAccion(
      titulo: 'Revertir venta',
      icono: Icons.undo_rounded,
      cuerpo: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 20×20 T3 · m084-05: el importe MANDA y cada
          // consecuencia va en su línea — fuera el párrafo
          // jurídico único con el monto entre paréntesis.
          Text(
              fmtMonto(((v['precio_unitario'] as num?)
                          ?.toDouble() ??
                      0) *
                  ((v['cantidad'] as num?)?.toDouble() ?? 0)),
              style: AppTexto.titulo),
          const Text('CUP · reverso auditable de esta venta'),
          const SizedBox(height: AppEspacio.sm),
          Text(
              // 1.39 G-A-39: la frase de stock se compone por
              // tipo — antes prometía dosis+pomo también para el
              // agua suelta (sin dosis) y para la dosis sin agua
              // (sin devolución de agua).
              '• ${switch (v['tipo']) {
                'dosis_con_agua' =>
                  'La dosis vuelve al pomo y el pomo vuelve al agua común',
                'agua_suelta' => 'El pomo vuelve al agua común',
                _ => 'La dosis vuelve al pomo',
              }}'),
          if (com > 0)
            Text('• Se restan los ${fmtMonto(com)} CUP de '
                'comisión'),
          const SizedBox(height: AppEspacio.md),
          CampoTexto(
            controller: _motivoCtrl,
            etiqueta: 'Motivo (obligatorio)',
            errorText: _errorMotivo,
            onChanged: (_) {
              if (_errorMotivo != null) {
                setState(() => _errorMotivo = null);
              }
            },
          ),
          // «Polvo perdido» solo lo marca el dueño. Ventas
          // viejas sin pomo no lo ofrecen: su merma no se
          // puede atribuir a un pomo.
          if (mostrarCheckboxPolvoPerdido(widget.esDueno) &&
              (v['pomo_id'] as num?) != null)
            CheckboxListTile(
              value: _polvoPerdido,
              contentPadding: EdgeInsets.zero,
              title: const Text('El polvo se perdió físicamente'),
              // 20×20 T2 · m085-01: la explicación de dos
              // líneas solo se despliega AL MARCARLO — sin
              // marcar, el control ocasional ocupaba ~3
              // líneas permanentes de la hoja.
              subtitle: _polvoPerdido
                  ? const Text(
                      'La reversión anula cobro y comisión y la '
                      'pérdida queda como salida no vendida.')
                  : null,
              onChanged: (x) =>
                  setState(() => _polvoPerdido = x ?? false),
            ),
        ],
      ),
      pie: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
          ),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            // F2B-08: «Revertir» conserva su señal de PELIGRO
            // también en el botón que confirma (antes el
            // primario de la casa la perdía justo al confirmar
            // dinero).
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColores.error,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _revertir,
              icon: const Icon(Icons.undo_rounded, size: 18),
              label: const Text('Revertir'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Flujo completo de reversión de una venta de Servicios:
/// guardarraíles (pomo desactivado / lote cerrado), hoja con
/// motivo, op encolada y avisos. Devuelve true si el reverso
/// quedó registrado. Es EL MISMO flujo para la venta de hoy y
/// para la de cualquier día del historial: la op de reversión
/// existente no distingue días.
/// 20×20 T5 · m085-02: reversiones en curso, por id de
/// venta — un segundo toque sobre la MISMA venta no abre
/// otra hoja ni encola un segundo reverso mientras la
/// primera sigue abierta.
final Set<int> _reversionesEnCurso = <int>{};

Future<bool> revertirVentaServicioUI(
  BuildContext context,
  Map<String, dynamic> v, {
  required bool esDueno,
  required void Function(String mensaje, {bool error}) aviso,
}) async {
  final idVentaGuard = (v['id'] as num?)?.toInt();
  if (idVentaGuard != null &&
      !_reversionesEnCurso.add(idVentaGuard)) {
    return false;
  }
  try {
    return await _revertirVentaServicioUIReal(context, v,
        esDueno: esDueno, aviso: aviso);
  } finally {
    if (idVentaGuard != null) {
      _reversionesEnCurso.remove(idVentaGuard);
    }
  }
}

Future<bool> _revertirVentaServicioUIReal(
  BuildContext context,
  Map<String, dynamic> v, {
  required bool esDueno,
  required void Function(String mensaje, {bool error}) aviso,
}) async {
  // 1.49 (A8b-11): delega en el helper compartido.
  String limpio(Object e) => textoErrorLimpio(e);
  final pomoId = (v['pomo_id'] as num?)?.toInt();
  // Guardarraíl: si el pomo ya fue desactivado por el dueño, la
  // reversión está BLOQUEADA con motivo visible (la dosis no
  // puede volver a un pomo desactivado). Ventas viejas de la
  // época de lotes (pomo_id NULL) conservan su guardarraíl.
  if (pomoId != null) {
    final pomos = await LocalDb.instance.allMirror('servicio_pomos');
    final pomo = pomos
        .where((l) => (l['id'] as num?)?.toInt() == pomoId)
        .toList();
    // 1.50 A8b-24: fila AUSENTE en el espejo — el reverso
    // se bloquea hasta sincronizar y reintentar (antes la
    // ausencia se leía como «sin guardarraíl» y el reverso
    // se encolaba igual, a ciegas).
    if (pomo.isEmpty) {
      AppLog.error('servicios', 'reverso_sin_pomo_espejo',
          d: 'pomo_id=$pomoId venta=${v['id']}');
      aviso(
          'El pomo de esta venta aún no bajó a este teléfono: '
          'sincroniza y vuelve a intentarlo.',
          error: true);
      return false;
    }
    if ((pomo.first['activo'] as num?)?.toInt() != 1) {
      aviso('El pomo de esta venta ya fue desactivado por el dueño',
          error: true);
      return false;
    }
  } else {
    final loteId = (v['lote_id'] as num?)?.toInt();
    if (loteId != null) {
      final lotes = await LocalDb.instance.allMirror('servicio_lotes');
      final lote = lotes
          .where((l) => (l['id'] as num?)?.toInt() == loteId)
          .toList();
      // 1.50 A8b-24: fila ausente en el espejo — bloquear
      // el reverso hasta sincronizar, como con el pomo.
      if (lote.isEmpty) {
        AppLog.error('servicios', 'reverso_sin_lote_espejo',
            d: 'lote_id=$loteId venta=${v['id']}');
        aviso(
            'El lote de esta venta aún no bajó a este '
            'teléfono: sincroniza y vuelve a intentarlo.',
            error: true);
        return false;
      }
      if ('${lote.first['estado'] ?? ''}' != 'activo') {
        aviso('El lote de esta venta ya fue cerrado por el dueño',
            error: true);
        return false;
      }
    }
  }
  if (!context.mounted) return false;
  final res = await showModalBottomSheet<
      ({String motivo, bool polvoPerdido})>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => HojaRevertirVenta(venta: v, esDueno: esDueno),
  );
  if (res == null) return false;
  try {
    await revertirVentaServicio(
      ventaId: (v['id'] as num).toInt(),
      motivo: res.motivo,
      polvoPerdido: res.polvoPerdido,
      pomoId: pomoId,
      cantidad: (v['cantidad'] as num?)?.toInt(),
    );
  } catch (e) {
    if (context.mounted) aviso(limpio(e), error: true);
    return false;
  }
  // 20×20 T5 · m064a-01: el éxito NO se avisa aquí —
  // el llamador recarga primero y avisa después (el
  // orden corregido en 1.36: éxito tras la recarga,
  // para que el aviso no prometa un estado que la
  // pantalla aún no enseña). T3 · m085-03 se conserva:
  // ningún aviso sale de esta función tras el reverso.
  return true;
}

/// La venta original de un reverso, por PK (sin escanear el
/// espejo completo).
Future<Map<String, dynamic>?> ventaOriginalServicio(
    Map<String, dynamic> v) async {
  final origId = (v['reverso_de'] as num?)?.toInt();
  if (origId == null) return null;
  final filas =
      await LocalDb.instance.mirrorPorIds('servicio_ventas', [origId]);
  return filas.isEmpty ? null : filas.first;
}

/// Detalle ÚNICO de una venta de Servicios (Hoy e Historial):
/// monto grande y tipo arriba, el CLIENTE como protagonista
/// (G-2), el resto en filas y Revertir al pie cuando aplica
/// (misma condición que el botón de la fila: ni reverso, ni ya
/// reversada, ni aún en cola).
Future<void> mostrarDetalleVentaServicio(
  BuildContext context, {
  required Map<String, dynamic> venta,
  required List<Map<String, dynamic>> pomos,
  required bool yaReversada,
  required void Function(Map<String, dynamic> venta) onRevertir,
  // X4-04 (Y4): la venta es de un cliente protegido y quien
  // mira NO es el dueño: el detalle (la drill-down de
  // «Ventas de hoy» y del Historial) enmascara nombre e
  // importe y no ofrece Revertir, igual que sus filas.
  bool protegida = false,
}) async {
  final v = venta;
  final esReverso = (v['reverso_de'] as num?) != null;
  // 1.39 (Argón M3A-06): 'casa' puede venir bool/texto
  // según la serialización de la fila — el punto tolerante
  // único es esCasaTolerante (un cast duro reventaba el
  // detalle entero con TypeError).
  final esCasa = esCasaTolerante(v['casa']);
  final enCola = v['en_cola'] == true;
  final precio = (v['precio_unitario'] as num?)?.toDouble() ?? 0;
  final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
  final monto = precio * cant;
  final tipoTxt = etiquetaTipoServicio('${v['tipo']}');
  final com = (v['comision_monto'] as num?)?.toDouble() ??
      ((v['comision_unitaria'] as num?)?.toDouble() ?? 0) * cant;
  final original = await ventaOriginalServicio(v);
  final fecha = '${v['fecha'] ?? ''}';
  final fecha10 = fecha.length >= 10 ? fecha.substring(0, 10) : fecha;
  final motivo = '${v['motivo'] ?? ''}'.trim();
  if (!context.mounted) return;

  Widget fila(String e, String valor) => Padding(
        padding: const EdgeInsets.only(bottom: AppEspacio.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 92, child: Text(e, style: AppTexto.secundario)),
            Expanded(child: Text(valor, style: AppTexto.cuerpo)),
          ],
        ),
      );

  await showDialog<void>(
    context: context,
    builder: (ctx) => DialogoApp(
      titulo: esReverso ? 'Reverso · $tipoTxt' : tipoTxt,
      iconoTitulo: esReverso ? Icons.undo_rounded : Icons.bolt_rounded,
      contenido: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // G-2: el monto manda — es lo primero que se lee.
            // X4-04: en una venta protegida (no-dueño) el
            // importe NO se lee.
            // DES-TI-08 (aprobada por Jc 2026-11-21): lo de
            // protegido se dice UNA sola vez — en el valor
            // del campo CLIENTE, con el candado de la casa y
            // sin emoji —; la fila que lo repetía aquí en
            // lugar del monto desaparece.
            if (!protegida)
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('${fmtMonto(monto)} CUP',
                      style: AppTexto.metrica.copyWith(
                          color: esReverso ? AppColores.error : null)),
                  const SizedBox(width: AppEspacio.sm),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                        cant > 1
                            ? '$cant × ${fmtMonto(precio)} CUP'
                            : '${fmtMonto(precio)} CUP',
                        style: AppTexto.secundario),
                  ),
                ],
              ),
            // SL-X2 (G06-5): el chip de sync del detalle
            // SALE — la sync se dice una sola vez (el icono
            // de cabecera), no por venta. Quedan los
            // estados de la venta misma.
            if (yaReversada || esCasa) ...[
              const SizedBox(height: AppEspacio.xs),
              Wrap(
                spacing: AppEspacio.sm,
                children: [
                  if (yaReversada && !esReverso)
                    const ChipEstado.semantico(
                      texto: 'Revertida',
                      significado: SignificadoChip.error,
                      icono: Icons.undo_rounded,
                    ),
                  if (esCasa)
                    // P-GES-52: la venta marcada Casa ES el
                    // consumo propio del dueño (sin cliente):
                    // se nombra así, separado de la «Cuenta
                    // Casa» del cliente, que se cobra igual.
                    const ChipEstado.semantico(
                      texto: 'Consumo del dueño · sin cobro',
                      significado: SignificadoChip.alerta,
                      icono: Icons.star_rounded,
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppEspacio.md),
            // G-2: el comprador es el dato más importante de
            // la venta — nombre grande, no una fila más.
            Text('CLIENTE', style: AppTexto.metadato),
            if (protegida)
              // DES-TI-08: la única mención de protegido del
              // diálogo — candado de la casa junto al valor.
              const Row(
                children: [
                  Icon(Icons.lock_rounded,
                      size: 18, color: AppColores.naranja),
                  SizedBox(width: AppEspacio.xs),
                  Text('Cliente protegido',
                      style: AppTexto.titulo),
                ],
              )
            else
              Text(nombreClienteVentaServicio(v),
                  style: AppTexto.titulo),
            const Divider(height: 24),
            fila('Fecha',
                '${fecha10.isEmpty ? '—' : fmtFecha(fecha10)} · ${horaVentaServicio(v)}'),
            fila('Pomo', nombrePomoVenta(v, pomos)),
            fila('Cantidad', '$cant'),
            fila('Método',
                v['metodo'] == null ? '—' : etiquetaMetodoServicio('${v['metodo']}')),
            fila('Registrado por',
                '${v['registrado_por_nombre'] ?? '—'}'),
            // 20×20 T5 · m070a-02: una venta YA
            // reversada no enseña su comisión como
            // ganada: el reverso la deshizo (el texto
            // excluía el reverso mismo, no la venta
            // reversada).
            if (com > 0 && !protegida && !yaReversada)
              fila('Comisión', '${fmtMonto(com)} CUP'),
            if (com > 0 && !protegida && yaReversada)
              fila('Comisión', 'Revertida con la venta'),
            if (motivo.isNotEmpty) fila('Motivo', motivo),
            if (original != null) ...[
              const EncabezadoSeccion(titulo: 'Venta original'),
              fila('Tipo',
                  etiquetaTipoServicio('${original['tipo']}')),
              fila('Cliente',
                  protegida
                      ? 'Cliente protegido'
                      : nombreClienteVentaServicio(original)),
              if (!protegida)
                fila('Monto',
                    '${fmtMonto(((original['precio_unitario'] as num?)?.toDouble() ?? 0) * ((original['cantidad'] as num?)?.toDouble() ?? 0))} CUP'),
              fila('Fecha', (() {
                final f = '${original['fecha'] ?? ''}';
                return f.length >= 10 ? fmtFecha(f.substring(0, 10)) : f;
              })()),
            ],
          ],
        ),
      acciones: [
        // Una venta aún en cola no se revierte (no tiene id de
        // espejo): se deshace al vender, en sus 15 s.
        // X4-04: una venta protegida tampoco se revierte
        // desde la vista del no-dueño (su hoja enseña el
        // importe): revertirla es acción del dueño.
        if (!esReverso && !yaReversada && !enCola && !protegida)
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              onRevertir(v);
            },
            child: const Text('Revertir',
                style: TextStyle(color: AppColores.error)),
          ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}
