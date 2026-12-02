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
      );
    } else {
      editor = EditorPlanNutricional(
        clienteId: '${s.clienteId}',
        nombreCliente: s.nombre,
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
      child: InkWell(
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
    );
  }
}
