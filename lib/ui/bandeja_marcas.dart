/// Bandeja «Marcas por verificar» (línea tras la 1.48 ·
/// MV): la cola de las marcas con premio que los clientes
/// pidieron verificar desde su app, para TODOS los
/// clientes en un solo sitio — hasta hoy había que abrir
/// la ficha de cada cliente para enterarse.
///
/// La alimentan las RPC en línea `admin_verificaciones_
/// marca_pendientes` / `admin_verificar_marca` /
/// `admin_rechazar_marca`, con la guarda de personal en el
/// servidor: la ven y la resuelven los entrenadores y el
/// dueño, y queda registrado quién resolvió cada marca
/// (la primera resolución manda). Las de clientes
/// protegidos solo las ve y resuelve el dueño: el
/// servidor ni siquiera las manda a un entrenador.
///
/// En línea por naturaleza, como la pantalla de marcas de
/// la ficha: sin conexión se dice y un error jamás se
/// pinta como una cola vacía.
library;

import 'package:flutter/material.dart';

import '../clientes_cli.dart';
import '../errores_sync.dart';
import '../marcas_cliente.dart';
import '../negocio.dart' show fmtFecha;
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';

class BandejaMarcasScreen extends StatefulWidget {
  final MarcasClienteService? servicio;

  const BandejaMarcasScreen({super.key, this.servicio});

  @override
  State<BandejaMarcasScreen> createState() => _BandejaMarcasScreenState();
}

class _BandejaMarcasScreenState extends State<BandejaMarcasScreen> {
  late final MarcasClienteService _servicio =
      widget.servicio ?? MarcasClienteService();

  List<SolicitudMarcaPendiente> _cola = const [];
  bool _cargando = true;
  bool _sinConexion = false;
  bool _errorServidor = false;
  int _generacion = 0;
  final Set<int> _resolviendo = <int>{};
  final Map<int, String> _errorPorMarca = <int, String>{};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final gen = ++_generacion;
    if (mounted) {
      setState(() {
        _cargando = true;
        _sinConexion = false;
        _errorServidor = false;
      });
    }
    try {
      final cola = await _servicio.pendientes();
      if (!mounted || gen != _generacion) return;
      setState(() {
        _cola = cola;
        _errorPorMarca.clear();
        _cargando = false;
      });
    } catch (e) {
      if (!mounted || gen != _generacion) return;
      setState(() {
        _cargando = false;
        _sinConexion = esErrorDeRed(e);
        _errorServidor = !_sinConexion;
      });
    }
  }

  void _quitarDeLaCola(int marcaId) {
    setState(() {
      _cola = [
        for (final s in _cola)
          if (s.marcaId != marcaId) s,
      ];
      _errorPorMarca.remove(marcaId);
    });
  }

  Future<void> _verificar(SolicitudMarcaPendiente s) async {
    if (_resolviendo.contains(s.marcaId)) return;
    final confirma = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Verificar marca',
        contenido: Text(textoConfirmacionMarca(
          ejercicio: (s.ejercicioNombre ?? '').trim().isEmpty
              ? 'Ejercicio'
              : s.ejercicioNombre!,
          pesoKg: s.peso,
          fecha: fmtFecha(s.fecha),
        )),
        acciones: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Verificar')),
        ],
      ),
    );
    if (confirma != true || !mounted) return;
    setState(() {
      _resolviendo.add(s.marcaId);
      _errorPorMarca.remove(s.marcaId);
    });
    try {
      final r = await _servicio.verificar(s.marcaId);
      if (!mounted) return;
      _quitarDeLaCola(s.marcaId);
      if (r.yaVerificada) {
        final nombreAval = (r.marca.verificadaPor ?? '').trim();
        final quien = r.marca.verificadaRol == 'dueno'
            ? 'el dueño'
            : (nombreAval.isEmpty ? 'un entrenador' : nombreAval);
        mostrarSnack(context, 'Ya estaba verificada por $quien.');
      } else {
        mostrarSnack(context, 'Marca verificada.',
            significado: SignificadoChip.exito);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorPorMarca[s.marcaId] =
            'No se pudo verificar: ${mensajeErrorAmable(e)}');
        mostrarSnack(context,
            'No se pudo verificar la marca: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _resolviendo.remove(s.marcaId));
    }
  }

  Future<void> _rechazar(SolicitudMarcaPendiente s) async {
    if (_resolviendo.contains(s.marcaId)) return;
    final motivo = await showDialog<String>(
      context: context,
      builder: (ctx) => _DialogoRechazoMarca(solicitud: s),
    );
    if (motivo == null || !mounted) return;
    setState(() {
      _resolviendo.add(s.marcaId);
      _errorPorMarca.remove(s.marcaId);
    });
    try {
      final r = await _servicio.rechazar(s.marcaId, motivo);
      if (!mounted) return;
      _quitarDeLaCola(s.marcaId);
      if (r.yaRechazada) {
        final nombre = (r.resueltaPor ?? '').trim();
        final quien = r.resueltaRol == 'dueno'
            ? 'el dueño'
            : (nombre.isEmpty ? 'un entrenador' : nombre);
        mostrarSnack(context, 'Ya estaba rechazada por $quien.');
      } else {
        mostrarSnack(context, 'Marca rechazada: el cliente verá el motivo.',
            significado: SignificadoChip.exito);
      }
    } on RechazoMarcaDenegado catch (e) {
      if (!mounted) return;
      if (e.codigo == 'MARCA_YA_VERIFICADA') {
        _quitarDeLaCola(s.marcaId);
        mostrarSnack(context, 'Esa marca ya quedó verificada.');
      } else if (e.codigo == 'SIN_SOLICITUD_PENDIENTE') {
        _quitarDeLaCola(s.marcaId);
        mostrarSnack(context, 'Esa petición ya no está pendiente.');
      } else {
        setState(() => _errorPorMarca[s.marcaId] =
            'No se pudo rechazar: falta el motivo.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorPorMarca[s.marcaId] =
            'No se pudo rechazar: ${mensajeErrorAmable(e)}');
        mostrarSnack(context,
            'No se pudo rechazar la marca: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _resolviendo.remove(s.marcaId));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron(context, 'Marcas por verificar'),
      body: RefrescoIron(
        onRefresh: _cargar,
        child: ListView(
          padding: const EdgeInsets.all(AppEspacio.md),
          children: [
            const Text(
              'Las marcas con premio que los clientes pidieron '
              'verificar desde su app. Confirma solo las que '
              'presenciaste: al verificar, el premio del logro '
              'se desbloquea para el cliente; al rechazar, el '
              'cliente lee tu motivo y puede repetir la marca.',
              style: AppTexto.secundario,
            ),
            const SizedBox(height: AppEspacio.md),
            if (_cargando)
              const CruceEstados(
                  estado: 'cargando',
                  child: Tarjeta(
                    child: Row(
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child:
                              CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: AppEspacio.sm),
                        Expanded(child: Text('Marcas: consultando la cola…')),
                      ],
                    ),
                  ))
            else if (_sinConexion || _errorServidor) ...[
              AvisoEstado(
                tipo: TipoAviso.error,
                texto: _sinConexion
                    ? 'Sin conexión: la cola vive en el servidor '
                        'y no en este teléfono, así que no se '
                        'puede consultar ahora.'
                    : 'No se pudo consultar la cola. '
                        'Inténtalo de nuevo.',
              ),
              const SizedBox(height: AppEspacio.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _cargar,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Reintentar'),
                ),
              ),
            ] else if (_cola.isEmpty)
              const EstadoVacio(
                icono: Icons.verified_rounded,
                titulo: 'Sin marcas por verificar',
                subtitulo: 'Ningún cliente espera el aval del '
                    'equipo ahora mismo.',
              )
            else
              for (final s in _cola) _fila(s),
          ],
        ),
      ),
    );
  }

  Widget _fila(SolicitudMarcaPendiente s) {
    final resolviendo = _resolviendo.contains(s.marcaId);
    final nombre = (s.clienteNombre ?? '').trim();
    final ejercicio = (s.ejercicioNombre ?? '').trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(nombre.isEmpty ? 'Cliente ${s.clienteId}' : nombre,
                style: AppTexto.titulo),
            const SizedBox(height: AppEspacio.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    ejercicio.isEmpty ? 'Marca sin ejercicio' : ejercicio,
                    style: AppTexto.subtitulo,
                  ),
                ),
                const SizedBox(width: AppEspacio.sm),
                Text(fmtPesoKg(s.peso), style: AppTexto.titulo),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            Text(
              'Marca del ${fmtFecha(s.fecha)}'
              '${s.solicitadaEn == null ? '' : ' · Pedida el ${_fmtDia(s.solicitadaEn!)}'}',
              style: AppTexto.secundario,
            ),
            const SizedBox(height: AppEspacio.sm),
            Wrap(
              spacing: AppEspacio.sm,
              runSpacing: AppEspacio.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DefaultTextStyle.merge(
                  style: const TextStyle(fontWeight: FontWeight.w700),
                  child: const ChipEstado.semantico(
                    significado: SignificadoChip.neutral,
                    texto: 'Sin verificar',
                    icono: Icons.hourglass_empty_rounded,
                  ),
                ),
                if (ejercicio.isNotEmpty)
                  TextButton.icon(
                    onPressed:
                        resolviendo ? null : () => _verificar(s),
                    icon: AnimatedSwitcher(
                      duration: AppMovimiento.corta,
                      child: resolviendo
                          ? const SizedBox(
                              key: ValueKey('spin'),
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.check_circle_outline_rounded,
                              key: ValueKey('icon'),
                              size: 18),
                    ),
                    label:
                        Text(resolviendo ? 'Resolviendo…' : 'Verificar'),
                  ),
                TextButton.icon(
                  onPressed: resolviendo ? null : () => _rechazar(s),
                  icon: const Icon(Icons.cancel_outlined, size: 18),
                  label: const Text('Rechazar'),
                ),
              ],
            ),
            if (_errorPorMarca[s.marcaId] != null) ...[
              const SizedBox(height: AppEspacio.xs),
              Row(
                children: [
                  Expanded(
                    child: Text(_errorPorMarca[s.marcaId]!,
                        style: AppTexto.metadato.copyWith(
                            color: AppColores.errorTexto(context))),
                  ),
                  TextButton(
                    onPressed: _cargar,
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _fmtDia(DateTime f) {
    String d(int n) => n.toString().padLeft(2, '0');
    return '${d(f.day)}/${d(f.month)}/${f.year}';
  }
}

/// El diálogo del rechazo: el motivo es obligatorio
/// porque el cliente lo va a leer tal cual en su app.
class _DialogoRechazoMarca extends StatefulWidget {
  final SolicitudMarcaPendiente solicitud;
  const _DialogoRechazoMarca({required this.solicitud});

  @override
  State<_DialogoRechazoMarca> createState() => _DialogoRechazoMarcaState();
}

class _DialogoRechazoMarcaState extends State<_DialogoRechazoMarca> {
  final _control = TextEditingController();

  @override
  void dispose() {
    _control.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.solicitud;
    final nombre = (s.clienteNombre ?? '').trim();
    final valido = _control.text.trim().isNotEmpty;
    return DialogoApp(
      titulo: 'Rechazar verificación',
      contenido: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${nombre.isEmpty ? 'El cliente' : nombre} no recibirá '
            'el premio de esta marca (${(s.ejercicioNombre ?? 'Ejercicio')} '
            '· ${fmtPesoKg(s.peso)}). El motivo lo leerá en su app '
            'y podrá repetir la marca y pedirla de nuevo.',
            style: AppTexto.secundario,
          ),
          const SizedBox(height: AppEspacio.sm),
          TextField(
            controller: _control,
            autofocus: true,
            minLines: 2,
            maxLines: 4,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Motivo del rechazo',
              hintText: 'Ej.: no la presenció ningún entrenador',
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed:
                valido ? () => Navigator.of(context).pop(_control.text.trim()) : null,
            child: const Text('Rechazar')),
      ],
    );
  }
}
