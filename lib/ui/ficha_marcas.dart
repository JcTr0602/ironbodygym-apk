/// 1.30 (§14 · Marcas verificadas): la pantalla de las
/// marcas personales que un cliente registra en su app,
/// abierta desde su ficha. Cada marca lleva su sello de
/// estado y, si está sin verificar, el botón «Verificar»:
/// el aval queda registrado en el servidor (quién y
/// cuándo) y la primera verificación manda.
///
/// La ficha ya pintó con su espejo local antes de llegar
/// aquí (offline-first intacto): esta pantalla es en línea
/// por naturaleza — las marcas viven en el servidor, no en
/// el espejo — y lo dice cuando no hay conexión; nunca
/// presenta un error como si no hubiera marcas.
library;

import 'package:flutter/material.dart';

import '../clientes_cli.dart';
import '../errores_sync.dart';
import '../marcas_cliente.dart';
import '../negocio.dart' show fmtFecha;
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';


class MarcasClienteScreen extends StatefulWidget {
  final int clienteId;
  final String nombreCliente;
  final MarcasClienteService? servicio;

  const MarcasClienteScreen({
    super.key,
    required this.clienteId,
    required this.nombreCliente,
    this.servicio,
  });

  @override
  State<MarcasClienteScreen> createState() => _MarcasClienteScreenState();
}

class _MarcasClienteScreenState extends State<MarcasClienteScreen> {
  late final MarcasClienteService _servicio =
      widget.servicio ?? MarcasClienteService();

  List<MarcaServidor> _marcas = const [];
  bool _cargando = true;
  bool _sinConexion = false;
  // G-A-08 (1.39): el servidor respondió y rechazó (o la
  // respuesta vino malformada) NO es «sin conexión»: se
  // pinta el aviso neutro con Reintentar. La clasificación
  // es la única de la casa: esErrorDeRed (errores_sync).
  bool _errorServidor = false;
  int _generacion = 0;
  final Set<int> _verificando = <int>{};
  // 1.36 H-B2 (136-536): error de verificación POR MARCA, en
  // línea en su fila con su reintento (antes solo un snack).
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
      final marcas = await _servicio.consultar(widget.clienteId);
      if (!mounted || gen != _generacion) return;
      setState(() {
        // P-GES-41: orden por trabajo pendiente (sin verificar
        // primero) y los errores por marca se limpian al recargar.
        _marcas = ordenarMarcasPorPendiente(marcas, (m) => m.verificada);
        _errorPorMarca.clear();
        _cargando = false;
      });
    } catch (e) {
      if (!mounted || gen != _generacion) return;
      setState(() {
        _cargando = false;
        // G-A-08: se CLASIFICA antes de rotular — solo
        // red/timeout es «sin conexión»; PostgrestException
        // y StateError del servicio van al aviso neutro.
        _sinConexion = esErrorDeRed(e);
        _errorServidor = !_sinConexion;
      });
    }
  }

  Future<void> _verificar(MarcaServidor m) async {
    // Guarda anti-doble-toque: un aval por toque.
    if (_verificando.contains(m.id)) return;
    // P-GES-41: verificar deja de ser un toque ciego — la
    // confirmación nombra ejercicio, peso y fecha antes de avalar.
    final confirma = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Verificar marca',
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(textoConfirmacionMarca(
              ejercicio: (m.ejercicioNombre ?? '').trim().isEmpty
                  ? 'Ejercicio'
                  : m.ejercicioNombre!,
              pesoKg: m.peso,
              fecha: fmtFecha(m.fecha),
            )),
            const SizedBox(height: AppEspacio.sm),
            // 1.50 (B2b-19): la consecuencia se dice al
            // confirmar, no en un párrafo fijo de la lista.
            const Text(
              'Deja registrado quién la avaló y cuándo; '
              'editarla en la app le retira el aval.',
              style: AppTexto.secundario,
            ),
          ],
        ),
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
      _verificando.add(m.id);
      _errorPorMarca.remove(m.id);
    });
    try {
      final r = await _servicio.verificar(m.id);
      if (!mounted) return;
      setState(() {
        final i = _marcas.indexWhere((x) => x.id == m.id);
        if (i >= 0) _marcas[i] = r.marca;
      });
      if (r.yaVerificada) {
        // Otro del personal llegó primero: se pinta su
        // aval (vino en la respuesta) y se dice con su
        // nombre, sin tocarle las mayúsculas.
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
        setState(() => _errorPorMarca[m.id] =
            'No se pudo verificar: ${mensajeErrorAmable(e)}');
        mostrarSnack(context,
            'No se pudo verificar la marca: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _verificando.remove(m.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Marcas en la app'),
      // 1.36 H-B2 (136-536): recarga por gesto (pull) además
      // del reintento del aviso de error.
      body: RefrescoIron(
        onRefresh: _cargar,
        // 1.49 (A6b-07): ListView.builder — antes TODAS las
        // marcas se construían al abrir (children + for);
        // ahora cada fila nace al entrar en pantalla. El
        // orden y el contenido son los de siempre: cabecera
        // (4 piezas), estado (carga/error/vacío) y las filas.
        child: ListView.builder(
        padding: const EdgeInsets.all(AppEspacio.md),
        itemCount: 4 +
            (_cargando
                ? 1
                : (_sinConexion || _errorServidor)
                    ? 3
                    : _marcas.isEmpty
                        ? 1
                        : _marcas.length),
        itemBuilder: (context, i) {
          switch (i) {
            case 0:
              return Text(widget.nombreCliente,
                  style: AppTexto.titulo);
            case 1:
              return const SizedBox(height: AppEspacio.xs);
            case 2:
              // 1.50 (B2b-19): una sola línea de contexto; la
              // consecuencia de verificar vive en el diálogo
              // de confirmación, donde se decide.
              return const Text(
                'Las marcas que registra en su app de Clientes.',
                style: AppTexto.secundario,
              );
            case 3:
              return const SizedBox(height: AppEspacio.md);
          }
          final j = i - 4;
          // 1.36 H-B2 (136-535): cruce skeleton→lista con
          // fundido (CruceEstados por estado de la pantalla).
          // 1.48 (F2A-07): UN patrón de carga para
          // Congelación, Marcas y Qué le falta — tarjeta con
          // spinner y texto, no filas falsas de esqueleto
          // (021-01).
          if (_cargando) {
            return const CruceEstados(
                estado: 'cargando',
                child: Tarjeta(
                  child: FilaVerificandoFicha(
                      texto: 'Cargando marcas…'),
                ));
          }
          if (_sinConexion || _errorServidor) {
            if (j == 0) {
              return AvisoEstado(
                tipo: TipoAviso.error,
                texto: _sinConexion
                    ? 'Sin conexión: las marcas viven en el '
                        'servidor y no en este teléfono, así que no '
                        'se pueden consultar ahora.'
                    : 'No se pudieron consultar las marcas. '
                        'Inténtalo de nuevo.',
              );
            }
            if (j == 1) {
              return const SizedBox(height: AppEspacio.sm);
            }
            return Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _cargar,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Reintentar'),
              ),
            );
          }
          if (_marcas.isEmpty) {
            return const EstadoVacio(
              icono: Icons.emoji_events_rounded,
              titulo: 'Sin marcas registradas',
              subtitulo: 'Este cliente aún no registra '
                  'marcas personales en su app.',
            );
          }
          return _fila(_marcas[j]);
        },
        ),
      ),
    );
  }

  Widget _fila(MarcaServidor m) {
    final verificando = _verificando.contains(m.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    // 1.48 (F2A-07): una marca sin ejercicio
                    // no se pinta «Ejercicio» a secas ni se
                    // ofrece verificarla (021-14).
                    (m.ejercicioNombre ?? '').trim().isEmpty
                        ? 'Marca sin ejercicio'
                        : m.ejercicioNombre!,
                    style: AppTexto.subtitulo,
                  ),
                ),
                const SizedBox(width: AppEspacio.sm),
                Text(fmtPesoKg(m.peso),
                    style: AppTexto.titulo),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            Text(fmtFecha(m.fecha), style: AppTexto.secundario),
            const SizedBox(height: AppEspacio.sm),
            Wrap(
              spacing: AppEspacio.sm,
              runSpacing: AppEspacio.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // P-GES-41: el sello «Verificada por el staff» se
                // queda en Gestión y gana peso visual (negrita).
                DefaultTextStyle.merge(
                  style: const TextStyle(fontWeight: FontWeight.w700),
                  child: ChipEstado.semantico(
                  significado: m.verificada
                      ? SignificadoChip.exito
                      : SignificadoChip.neutral,
                  texto: textoSelloMarca(m),
                  icono: m.verificada
                      ? Icons.verified_rounded
                      : Icons.hourglass_empty_rounded,
                  ),
                ),
                // 1.48 (F2A-07): sin ejercicio no se ofrece
                // verificar (021-14), y la acción «Verificar»
                // no usa el icono del sello «verificada» —
                // un icono no significa las dos cosas
                // (021-10).
                if (!m.verificada &&
                    (m.ejercicioNombre ?? '').trim().isNotEmpty)
                  // 1.50 (B2b-19): «Verificar» es la acción de la
                  // fila: FilledButton compacto, no un TextButton
                  // perdido junto al chip.
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed:
                        verificando ? null : () => _verificar(m),
                    // 136-535: el intercambio icono/spinner
                    // cruza con fundido, no de golpe.
                    icon: AnimatedSwitcher(
                      duration: AppMovimiento.corta,
                      child: verificando
                          ? const SizedBox(
                              key: ValueKey('spin'),
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.check_circle_outline_rounded,
                              key: ValueKey('icon'), size: 18),
                    ),
                    label: Text(
                        verificando ? 'Verificando…' : 'Verificar'),
                  ),
              ],
            ),
            if (_errorPorMarca[m.id] != null) ...[
              const SizedBox(height: AppEspacio.xs),
              Row(
                children: [
                  Expanded(
                    child: Text(_errorPorMarca[m.id]!,
                        style: AppTexto.metadato.copyWith(
                            color: AppColores.errorTexto(context))),
                  ),
                  TextButton(
                    onPressed: () => _verificar(m),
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
}
