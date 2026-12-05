/// 1.42 · PLANES-INICIO: la lista de solicitudes de plan
/// nutricional sin atender, destino de la fila de Inicio
/// «Planes nutricionales pedidos». Tocar una abre a la
/// persona en su editor de plan por la navegación de
/// siempre (la de la pestaña Progreso en clientes y la de
/// Acciones en invitados); al volver, la lista se relee —
/// la solicitud atendida al guardar desaparece sola.
library;

import 'package:flutter/material.dart';

import '../invitados.dart';
import '../planes_solicitudes.dart';
import '../tiempo.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'editor_plan_nutricional.dart';

class PlanesPendientesScreen extends StatefulWidget {
  /// Inyectables en tests: el lector y la apertura del
  /// editor. Null = servicio real y navegación real.
  final PlanesSolicitudesService? servicio;
  final Future<void> Function(
      BuildContext, SolicitudPlanPendiente)? alAbrir;

  const PlanesPendientesScreen({super.key, this.servicio, this.alAbrir});

  @override
  State<PlanesPendientesScreen> createState() =>
      _PlanesPendientesScreenState();
}

class _PlanesPendientesScreenState extends State<PlanesPendientesScreen> {
  late final PlanesSolicitudesService _svc =
      widget.servicio ?? PlanesSolicitudesService();
  List<SolicitudPlanPendiente> _lista = const [];
  bool _cargando = true;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = false;
    });
    try {
      final lista = await _svc.pendientes();
      if (!mounted) return;
      setState(() {
        _lista = lista;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _cargando = false;
        _error = true;
      });
    }
  }

  /// Abre el editor de plan de la persona. En invitados se
  /// resuelve antes si ya se convirtió (el editor abre
  /// bloqueado, como desde su ficha); si esa lectura falla,
  /// se abre sin la marca — el editor carga igual.
  Future<void> _abrirReal(SolicitudPlanPendiente s) async {
    if (widget.alAbrir != null) {
      await widget.alAbrir!(context, s);
      return;
    }
    if (!mounted) return;
    final Widget editor;
    if (s.esInvitado) {
      var convertido = false;
      var nombre = s.nombre;
      try {
        final d = await InvitadosService().detalle(s.invitadoId!);
        convertido = d.estado == 'convertido';
        if (d.nombre.trim().isNotEmpty) nombre = d.nombre;
      } catch (_) {}
      if (!mounted) return;
      editor = EditorPlanNutricional.invitado(
        invitadoId: s.invitadoId!,
        nombreInvitado: nombre,
        invitadoConvertido: convertido,
        // 1.45 · IA-PLAN-145: la solicitud viaja al
        // editor para que pueda entrar en modo borrador.
        solicitudId: s.id,
        objetivoSolicitud: s.objetivo,
      );
    } else {
      editor = EditorPlanNutricional(
        clienteId: '${s.clienteId}',
        nombreCliente: s.nombre,
        solicitudId: s.id,
        objetivoSolicitud: s.objetivo,
      );
    }
    await Navigator.of(context)
        .push(RutaIron(builder: (_) => editor));
    // Al volver: si el plan se guardó, la solicitud quedó
    // atendida en el servidor y sale de la lista al releer.
    if (mounted) _cargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Planes pedidos')),
      body: _cuerpo(),
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded,
                  size: 40, color: AppColores.alerta),
              const SizedBox(height: AppEspacio.md),
              const Text(
                'No se pudieron cargar las solicitudes. '
                'Revisa la conexión.',
                textAlign: TextAlign.center,
                style: AppTexto.cuerpo,
              ),
              const SizedBox(height: AppEspacio.md),
              FilledButton(
                onPressed: _cargar,
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }
    if (_lista.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle_rounded,
                  size: 40, color: AppColores.exito),
              const SizedBox(height: AppEspacio.md),
              const Text(
                'Sin solicitudes de plan pendientes',
                textAlign: TextAlign.center,
                style: AppTexto.subtitulo,
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        Text(
          _lista.length == 1
              ? '1 solicitud sin atender'
              : '${_lista.length} solicitudes sin atender',
          style: AppTexto.subtitulo,
        ),
        const SizedBox(height: AppEspacio.md),
        for (final s in _lista) ...[
          _fila(s),
          const SizedBox(height: AppEspacio.sm),
        ],
      ],
    );
  }

  Widget _fila(SolicitudPlanPendiente s) {
    final tipo = s.rotuloTipo;
    final objetivo = s.objetivo?.trim() ?? '';
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => _abrirReal(s),
            child: Row(
              children: [
                Icon(Icons.restaurant_menu_rounded,
                    color: AppColores.exito),
                const SizedBox(width: AppEspacio.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.nombre,
                          style: AppTexto.cuerpo
                              .copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        [
                          s.esInvitado ? 'Invitado' : 'Cliente',
                          if (tipo != null) tipo,
                          'pidió ${hace(s.creadoEn)}',
                        ].join(' · '),
                        style: AppTexto.secundario,
                      ),
                      if (objetivo.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          objetivo,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTexto.secundario,
                        ),
                      ],
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
          // 1.45 · IA-PLAN-145: la línea del borrador de
          // IA de esta solicitud (o su botón de encargo).
          ..._bloqueIa(s),
        ],
      ),
    );
  }

  /// El bloque de IA de la fila, según el estado del
  /// borrador (textos de la spec §6): sin borrador, el
  /// botón de encargo; con borrador, su estado en una
  /// línea propia; en fallo, el motivo y «Reintentar».
  List<Widget> _bloqueIa(SolicitudPlanPendiente s) {
    final estado = s.iaEstado;
    if (estado == null) {
      return [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _pedirIa(s),
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: const Text('Realizar con IA'),
          ),
        ),
      ];
    }
    final (texto, destacado) = switch (estado) {
      'pedido' => (
          'Plan encargado a la IA · esperando turno'
              '${s.iaEn != null ? ' · ${hace(s.iaEn)}' : ''}',
          false
        ),
      'armando' => (
          'Armando el plan…'
              '${s.iaEn != null ? ' · ${hace(s.iaEn)}' : ''}',
          false
        ),
      'listo' => ('✨ Borrador de IA listo para revisar', true),
      'fallo' => (
          'La IA no pudo armarlo: ${s.iaError ?? 'sin motivo'}',
          false
        ),
      _ => ('Borrador de IA: $estado', false),
    };
    return [
      const SizedBox(height: AppEspacio.xs),
      Row(
        children: [
          Expanded(
            child: Text(
              texto,
              style: AppTexto.secundario.copyWith(
                color: estado == 'fallo'
                    ? AppColores.alerta
                    : destacado
                        ? AppColores.exito
                        : null,
                fontWeight:
                    destacado ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
          if (estado == 'fallo')
            TextButton(
              onPressed: () => _pedirIa(s),
              child: const Text('Reintentar'),
            ),
        ],
      ),
    ];
  }

  /// El diálogo del encargo (spec §6): confirma y trae
  /// el interruptor «Avisar por WhatsApp cuando se
  /// apruebe», APAGADO por defecto — se enciende a mano
  /// por caso. En un invitado ya convertido no se
  /// ofrece: su plan se atiende por la vía de cliente.
  Future<void> _pedirIa(SolicitudPlanPendiente s) async {
    if (s.esInvitado) {
      try {
        final d = await InvitadosService().detalle(s.invitadoId!);
        if (d.estado == 'convertido') {
          if (mounted) {
            mostrarSnack(
                context,
                'Este invitado ya es cliente: su plan se '
                'atiende desde su ficha.',
                significado: SignificadoChip.alerta);
          }
          return;
        }
      } catch (_) {
        // Sin la lectura no se afirma la conversión: el
        // encargo sigue (la puerta real es el servidor).
      }
    }
    if (!mounted) return;
    var aviso = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Realizar con IA'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'La IA armará un borrador del plan de '
                '${s.nombre} con los datos de su solicitud. '
                'Tú lo revisas y lo apruebas al guardar en '
                'el editor; nada se aplica solo.',
                style: AppTexto.secundario,
              ),
              const SizedBox(height: AppEspacio.md),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                    'Avisar por WhatsApp cuando se apruebe'),
                value: aviso,
                onChanged: (v) => setLocal(() => aviso = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Encargar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _svc.planIaPedir(s.id, avisoWa: aviso);
      if (mounted) {
        mostrarSnack(context, 'Plan encargado a la IA.',
            significado: SignificadoChip.exito);
        _cargar();
      }
    } catch (_) {
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudo encargar el plan. Revisa la '
            'conexión e inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    }
  }
}
