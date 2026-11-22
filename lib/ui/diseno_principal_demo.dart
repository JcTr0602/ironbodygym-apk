/// Muestra de diseño 1.39 — tres propuestas de principal de Gestión.
///
/// ARCHIVO DE COMPOSICIÓN, NO DE PRODUCCIÓN. No lee base de datos,
/// no usa sesión, no sincroniza y no sustituye a la principal real.
/// Todos los datos visibles son exactamente los de la captura de
/// campo de Jc del 2026-11-22: domingo 22 de noviembre, sin turno
/// abierto, actualización 13:58, Gabriel con 2.200 CUP por liquidar,
/// 13 alertas de catálogo, 2 que vencen hoy, 52 atrasados,
/// 1 cumpleaños y 60 avisos de WhatsApp de hoy.
library;

import 'package:flutter/material.dart';

import 'componentes.dart';
import 'diseno.dart';
import 'indice_secciones.dart';
import 'marco.dart';

class DisenoPrincipalDemoApp extends StatelessWidget {
  const DisenoPrincipalDemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Iron Body Gestión — Propuestas de principal',
      theme: AppTema.sol(),
      darkTheme: AppTema.tacticoOscuro(),
      themeMode: ThemeMode.system,
      home: const DisenoPrincipalDemoScreen(),
    );
  }
}

class DisenoPrincipalDemoScreen extends StatefulWidget {
  const DisenoPrincipalDemoScreen({super.key});

  @override
  State<DisenoPrincipalDemoScreen> createState() =>
      _DisenoPrincipalDemoScreenState();
}

class _DisenoPrincipalDemoScreenState
    extends State<DisenoPrincipalDemoScreen> {
  final PageController _paginas = PageController();

  @override
  void dispose() {
    _paginas.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          const FondoProfundidad(),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                const _CabeceraMuestra(),
                const _LineaContextoMuestra(),
                const Padding(
                  padding: EdgeInsets.fromLTRB(
                      AppEspacio.lg, AppEspacio.xs, AppEspacio.lg, 0),
                  child: PuertaTodasSeccionesFina(onTap: _sinAccion),
                ),
                Expanded(
                  child: PageView(
                    controller: _paginas,
                    children: const [
                      _PropuestaA(),
                      _PropuestaB(),
                      _PropuestaC(),
                    ],
                  ),
                ),
                DockMostrador(
                  esDueno: true,
                  onCobrar: _sinAccion,
                  onServicio: _sinAccion,
                  onPase: _sinAccion,
                  onInscribir: _sinAccion,
                  onSuplemento: _sinAccion,
                  onGasto: _sinAccion,
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: const BarraPilares(
        activo: 0,
        esDueno: true,
        urgencias: 0,
        onTap: _sinAccionPilar,
      ),
    );
  }
}

void _sinAccion() {}

void _sinAccionPilar(int _) {}

class _CabeceraMuestra extends StatelessWidget {
  const _CabeceraMuestra();

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.xs),
        child: Row(
          children: [
            const CircleAvatar(
              radius: 17,
              backgroundColor: AppColores.naranja,
              child: Text(
                'J',
                style: TextStyle(
                  color: AppColores.sobreMarca,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Text(
                'Jctr0602',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTexto.cuerpo
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            IconButton(
              tooltip: 'Actividad reciente',
              icon: const Icon(Icons.history_rounded),
              onPressed: _sinAccion,
            ),
            IconButton(
              tooltip: 'Buscar en el gym',
              icon: const Icon(Icons.search_rounded),
              onPressed: _sinAccion,
            ),
            IconButton(
              tooltip: 'Sincronizar ahora',
              icon: Badge(
                label: const Text('1'),
                child: Icon(
                  Icons.sync_rounded,
                  color: AppColores.textoNaranja(context),
                ),
              ),
              onPressed: _sinAccion,
            ),
            IconButton(
              tooltip: 'Tema claro/oscuro',
              icon: Icon(
                Theme.of(context).brightness == Brightness.dark
                    ? Icons.wb_sunny_outlined
                    : Icons.nightlight_outlined,
              ),
              onPressed: _sinAccion,
            ),
          ],
        ),
      ),
    );
  }
}

class _LineaContextoMuestra extends StatelessWidget {
  const _LineaContextoMuestra();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'domingo 22 de noviembre · Sin turno abierto',
              style: AppTexto.secundario,
            ),
          ),
          Text(
            'act. 13:58',
            style: AppTexto.metadato.copyWith(
              color: AppColores.textoSecundario(context),
            ),
          ),
          const SizedBox(width: AppEspacio.xs),
          Icon(
            Icons.tune_rounded,
            size: 20,
            color: AppColores.textoSecundario(context),
          ),
        ],
      ),
    );
  }
}

class _LogoMarca extends StatelessWidget {
  final double tamano;

  const _LogoMarca({this.tamano = 44});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: tamano,
      height: tamano,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadio.md),
      ),
      padding: const EdgeInsets.all(3),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadio.sm),
        child: Image.asset(
          'assets/logo.jpg',
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}

class _EtiquetaZona extends StatelessWidget {
  final String texto;

  const _EtiquetaZona(this.texto);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Text(
        texto,
        style: AppTexto.cabeceraPanel.copyWith(
          color: AppColores.textoSecundario(context),
        ),
      ),
    );
  }
}

class _BotonLiquidar extends StatelessWidget {
  final bool expandido;

  const _BotonLiquidar({this.expandido = false});

  @override
  Widget build(BuildContext context) {
    final boton = FilledButton.tonal(
      style: AppTema.estiloBotonTonal(context),
      onPressed: _sinAccion,
      child: const Text('Liquidar Arqueo'),
    );
    return expandido
        ? SizedBox(width: double.infinity, child: boton)
        : boton;
  }
}

class _FilaAccion extends StatelessWidget {
  final IconData icono;
  final Color tinte;
  final Color iconoOscuro;
  final Color iconoClaro;
  final String titulo;
  final String? detalle;
  final String cifra;
  final Color? colorCifra;
  final Widget? accion;

  const _FilaAccion({
    required this.icono,
    required this.tinte,
    required this.iconoOscuro,
    required this.iconoClaro,
    required this.titulo,
    this.detalle,
    required this.cifra,
    this.colorCifra,
    this.accion,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: _sinAccion,
      borderRadius: BorderRadius.circular(AppRadio.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
        child: Row(
          children: [
            IconoModuloBadge(
              icono: icono,
              tinte: tinte,
              iconoOscuro: iconoOscuro,
              iconoClaro: iconoClaro,
            ),
            const SizedBox(width: AppEspacio.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titulo, style: AppTexto.subtitulo),
                  if (detalle != null) ...[
                    const SizedBox(height: 2),
                    Text(detalle!, style: AppTexto.secundario),
                  ],
                ],
              ),
            ),
            if (accion != null) ...[
              accion!,
              const SizedBox(width: AppEspacio.sm),
            ],
            Text(
              cifra,
              style: AppTexto.conTabulares(
                AppTexto.titulo.copyWith(color: colorCifra),
              ),
            ),
            const SizedBox(width: AppEspacio.xs),
            Icon(
              Icons.chevron_right_rounded,
              color: AppColores.textoSecundario(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilaTurnos extends StatelessWidget {
  const _FilaTurnos();

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: _sinAccion,
      borderRadius: BorderRadius.circular(AppRadio.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
        child: Row(
          children: [
            Icon(
              Icons.schedule_rounded,
              color: AppColores.textoSecundario(context),
            ),
            const SizedBox(width: AppEspacio.md),
            const Expanded(
              child: Text('Turnos de hoy', style: AppTexto.subtitulo),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: AppColores.textoSecundario(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniMetrica extends StatelessWidget {
  final String etiqueta;
  final String valor;
  final Color? color;

  const _MiniMetrica({
    required this.etiqueta,
    required this.valor,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          valor,
          style: AppTexto.conTabulares(
            AppTexto.displayPequeno.copyWith(color: color),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          etiqueta,
          style: AppTexto.secundario,
        ),
      ],
    );
  }
}

class _PropuestaA extends StatelessWidget {
  const _PropuestaA();

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const PageStorageKey('propuesta-a'),
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, AppEspacio.lg),
      children: [
        const Row(
          children: [
            _LogoMarca(tamano: 38),
            SizedBox(width: AppEspacio.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Mostrador de acción',
                      style: AppTexto.tituloPagina),
                  SizedBox(height: 2),
                  Text(
                    'Lo urgente primero; el dinero, a la vista.',
                    style: AppTexto.secundario,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppEspacio.md),
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconoModuloBadge(
                    icono: Icons.account_balance_wallet_rounded,
                    tinte: AppColores.metodoEfectivo,
                    iconoOscuro: AppColores.metodoEfectivo,
                    iconoClaro: AppColores.metodoEfectivoClaro,
                    tamanoIcono: 24,
                  ),
                  const SizedBox(width: AppEspacio.md),
                  const Expanded(
                    child: Text(
                      'EFECTIVO EN LA CALLE',
                      style: AppTexto.cabeceraPanel,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppEspacio.md),
              Text(
                '2.200 CUP',
                style: AppTexto.conTabulares(AppTexto.display),
              ),
              const SizedBox(height: AppEspacio.sm),
              const Row(
                children: [
                  Expanded(
                    child: Text(
                      'De Gabriel · pendiente de arqueo',
                      style: AppTexto.secundario,
                    ),
                  ),
                  SizedBox(width: AppEspacio.md),
                  _BotonLiquidar(),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.lg),
        const _EtiquetaZona('REQUIERE TU ACCIÓN'),
        Tarjeta(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
          child: Column(
            children: [
              _FilaAccion(
                icono: Icons.error_outline_rounded,
                tinte: AppColores.error,
                iconoOscuro: AppColores.errorIconoOscuro,
                iconoClaro: AppColores.errorOscuro,
                titulo: 'Atrasados',
                detalle: 'Recuperación pendiente',
                cifra: '52',
                colorCifra: AppColores.rojoDe(context),
              ),
              const Divider(height: 1),
              _FilaAccion(
                icono: Icons.event_rounded,
                tinte: AppColores.alerta,
                iconoOscuro: AppColores.chipAlertaOscuro,
                iconoClaro: AppColores.alertaOscuro,
                titulo: 'Vencen hoy',
                detalle: 'Avisar en un toque',
                cifra: '2',
                colorCifra: AppColores.ambarDe(context),
                accion: IconButton.filledTonal(
                  tooltip: 'Avisar a los que vencen hoy',
                  onPressed: _sinAccion,
                  icon: const Icon(Icons.chat_rounded, size: 20),
                ),
              ),
              const Divider(height: 1),
              const _FilaAccion(
                icono: Icons.inventory_2_rounded,
                tinte: AppColores.naranja,
                iconoOscuro: AppColores.naranjaTextoOscuro,
                iconoClaro: AppColores.bannerEnviandoB,
                titulo: 'Alertas de catálogo',
                detalle: 'Stock o precio',
                cifra: '13',
              ),
              const Divider(height: 1),
              const _FilaAccion(
                icono: Icons.chat_rounded,
                tinte: AppColores.exito,
                iconoOscuro: AppColores.exitoIconoOscuro,
                iconoClaro: AppColores.exitoIconoClaro,
                titulo: 'Avisos WhatsApp de hoy',
                cifra: '60',
              ),
              const Divider(height: 1),
              const _FilaAccion(
                icono: Icons.cake_rounded,
                tinte: AppColores.info,
                iconoOscuro: AppColores.chipInfoOscuro,
                iconoClaro: AppColores.infoOscuro,
                titulo: 'Cumpleaños',
                cifra: '1',
              ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.md),
        const _FilaTurnos(),
        const SizedBox(height: AppEspacio.lg),
        const _EtiquetaZona('TU MES · PRESIÓN OPERATIVA'),
        Tarjeta(
          child: Row(
            children: [
              Expanded(
                child: _MiniMetrica(
                  etiqueta: 'atrasados',
                  valor: '52',
                  color: AppColores.rojoDe(context),
                ),
              ),
              Expanded(
                child: _MiniMetrica(
                  etiqueta: 'vencen hoy',
                  valor: '2',
                  color: AppColores.ambarDe(context),
                ),
              ),
              const Expanded(
                child: _MiniMetrica(
                  etiqueta: 'avisos de hoy',
                  valor: '60',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PropuestaB extends StatelessWidget {
  const _PropuestaB();

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const PageStorageKey('propuesta-b'),
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.lg, AppEspacio.lg, AppEspacio.lg),
      children: [
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _LogoMarca(tamano: 50),
            SizedBox(width: AppEspacio.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Buen día, Jc', style: AppTexto.displayPequeno),
                  SizedBox(height: AppEspacio.xs),
                  Text(
                    'Domingo de control, cobro y recuperación.',
                    style: AppTexto.secundario,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppEspacio.lg),
        Tarjeta(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'DINERO POR RECOGER',
                style: AppTexto.cabeceraPanel,
              ),
              const SizedBox(height: AppEspacio.md),
              Text(
                '2.200 CUP',
                style: AppTexto.conTabulares(
                  AppTexto.display.copyWith(fontSize: 36),
                ),
              ),
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'Gabriel lo tiene en la calle. En cuanto lo liquide, '
                'este frente desaparece de la principal.',
                style: AppTexto.cuerpo,
              ),
              const SizedBox(height: AppEspacio.md),
              const _BotonLiquidar(expandido: true),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.lg),
        const _EtiquetaZona('FRENTE DE HOY'),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _TarjetaFrente(
                icono: Icons.error_outline_rounded,
                titulo: 'Atrasados',
                valor: '52',
                detalle: 'recuperar',
                color: AppColores.rojoDe(context),
              ),
            ),
            const SizedBox(width: AppEspacio.md),
            Expanded(
              child: _TarjetaFrente(
                icono: Icons.event_rounded,
                titulo: 'Vencen hoy',
                valor: '2',
                detalle: 'avisar en 1 toque',
                color: AppColores.ambarDe(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppEspacio.md),
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _TarjetaFrente(
                icono: Icons.chat_rounded,
                titulo: 'WhatsApp',
                valor: '60',
                detalle: 'avisos de hoy',
              ),
            ),
            SizedBox(width: AppEspacio.md),
            Expanded(
              child: _TarjetaFrente(
                icono: Icons.inventory_2_rounded,
                titulo: 'Catálogo',
                valor: '13',
                detalle: 'stock o precio',
              ),
            ),
          ],
        ),
        const SizedBox(height: AppEspacio.md),
        const Tarjeta(
          padding: EdgeInsets.symmetric(
              horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
          child: _FilaAccion(
            icono: Icons.cake_rounded,
            tinte: AppColores.info,
            iconoOscuro: AppColores.chipInfoOscuro,
            iconoClaro: AppColores.infoOscuro,
            titulo: 'Cumpleaños',
            detalle: 'Celebrar y fidelizar',
            cifra: '1',
          ),
        ),
        const SizedBox(height: AppEspacio.lg),
        const _FilaTurnos(),
        const SizedBox(height: AppEspacio.lg),
        const _EtiquetaZona('TU MES DE UN VISTAZO'),
        Tarjeta(
          padding: const EdgeInsets.all(AppEspacio.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'El mes pide recuperar, no solo mirar.',
                style: AppTexto.titulo,
              ),
              const SizedBox(height: AppEspacio.lg),
              Row(
                children: [
                  Expanded(
                    child: _MiniMetrica(
                      etiqueta: 'atrasados',
                      valor: '52',
                      color: AppColores.rojoDe(context),
                    ),
                  ),
                  Expanded(
                    child: _MiniMetrica(
                      etiqueta: 'vencen hoy',
                      valor: '2',
                      color: AppColores.ambarDe(context),
                    ),
                  ),
                  const Expanded(
                    child: _MiniMetrica(
                      etiqueta: 'avisos hoy',
                      valor: '60',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TarjetaFrente extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String valor;
  final String detalle;
  final Color? color;

  const _TarjetaFrente({
    required this.icono,
    required this.titulo,
    required this.valor,
    required this.detalle,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      onTap: _sinAccion,
      padding: const EdgeInsets.all(AppEspacio.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icono, color: color ?? AppColores.textoNaranja(context)),
          const SizedBox(height: AppEspacio.md),
          Text(
            valor,
            style: AppTexto.conTabulares(
              AppTexto.display.copyWith(color: color),
            ),
          ),
          const SizedBox(height: AppEspacio.xs),
          Text(titulo, style: AppTexto.subtitulo),
          const SizedBox(height: 2),
          Text(detalle, style: AppTexto.secundario),
        ],
      ),
    );
  }
}

class _PropuestaC extends StatelessWidget {
  const _PropuestaC();

  @override
  Widget build(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return ListView(
      key: const PageStorageKey('propuesta-c'),
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, AppEspacio.lg),
      children: [
        Container(
          padding: const EdgeInsets.all(AppEspacio.md),
          decoration: BoxDecoration(
            color: AppColores.grafitoTactico,
            borderRadius: BorderRadius.circular(AppRadio.lg),
            border: Border.all(
              color: oscuro
                  ? AppColores.bordeOscuro
                  : AppColores.carbonProfundo,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  _LogoMarca(tamano: 34),
                  SizedBox(width: AppEspacio.md),
                  Expanded(
                    child: Text(
                      'OPERACIÓN DE HOY',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.6,
                      ),
                    ),
                  ),
                  Text(
                    'Sin turno abierto',
                    style: TextStyle(
                      color: AppColores.textoSobreOscuroSuave,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppEspacio.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Expanded(
                    child: _MetricaPanelOscuro(
                      etiqueta: 'En la calle · Gabriel',
                      valor: '2.200 CUP',
                    ),
                  ),
                  const SizedBox(width: AppEspacio.md),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColores.naranja,
                      foregroundColor: AppColores.sobreMarca,
                    ),
                    onPressed: _sinAccion,
                    child: const Text('Liquidar Arqueo'),
                  ),
                ],
              ),
              const SizedBox(height: AppEspacio.md),
              const Divider(
                height: 1,
                color: AppColores.textoSobreOscuroMinimo,
              ),
              const SizedBox(height: AppEspacio.sm),
              const Row(
                children: [
                  Expanded(
                    child: _MetricaPanelOscuro(
                      etiqueta: 'Vencen hoy',
                      valor: '2',
                    ),
                  ),
                  Expanded(
                    child: _MetricaPanelOscuro(
                      etiqueta: 'Atrasados',
                      valor: '52',
                    ),
                  ),
                  Expanded(
                    child: _MetricaPanelOscuro(
                      etiqueta: 'Avisos WA',
                      valor: '60',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.lg),
        const _EtiquetaZona('FRENTE DE TRABAJO'),
        Tarjeta(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
          child: Column(
            children: [
              const _FilaAccion(
                icono: Icons.inventory_2_rounded,
                tinte: AppColores.naranja,
                iconoOscuro: AppColores.naranjaTextoOscuro,
                iconoClaro: AppColores.bannerEnviandoB,
                titulo: 'Alertas de catálogo',
                detalle: 'Stock o precio',
                cifra: '13',
              ),
              const Divider(height: 1),
              _FilaAccion(
                icono: Icons.event_rounded,
                tinte: AppColores.alerta,
                iconoOscuro: AppColores.chipAlertaOscuro,
                iconoClaro: AppColores.alertaOscuro,
                titulo: 'Vencen hoy',
                detalle: 'Abrir y avisar',
                cifra: '2',
                colorCifra: AppColores.ambarDe(context),
                accion: IconButton.filledTonal(
                  tooltip: 'Avisar a los que vencen hoy',
                  onPressed: _sinAccion,
                  icon: const Icon(Icons.chat_rounded, size: 20),
                ),
              ),
              const Divider(height: 1),
              _FilaAccion(
                icono: Icons.error_outline_rounded,
                tinte: AppColores.error,
                iconoOscuro: AppColores.errorIconoOscuro,
                iconoClaro: AppColores.errorOscuro,
                titulo: 'Atrasados',
                detalle: 'Abrir la lista accionable',
                cifra: '52',
                colorCifra: AppColores.rojoDe(context),
              ),
              const Divider(height: 1),
              const _FilaAccion(
                icono: Icons.cake_rounded,
                tinte: AppColores.info,
                iconoOscuro: AppColores.chipInfoOscuro,
                iconoClaro: AppColores.infoOscuro,
                titulo: 'Cumpleaños',
                cifra: '1',
              ),
              const Divider(height: 1),
              const _FilaAccion(
                icono: Icons.chat_rounded,
                tinte: AppColores.exito,
                iconoOscuro: AppColores.exitoIconoOscuro,
                iconoClaro: AppColores.exitoIconoClaro,
                titulo: 'Bandeja WhatsApp',
                detalle: 'Avisos de hoy',
                cifra: '60',
              ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.md),
        const _FilaTurnos(),
        const SizedBox(height: AppEspacio.lg),
        const _EtiquetaZona('TU MES · RESUMEN VISUAL'),
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _MiniMetrica(
                      etiqueta: 'atrasados',
                      valor: '52',
                      color: AppColores.rojoDe(context),
                    ),
                  ),
                  Expanded(
                    child: _MiniMetrica(
                      etiqueta: 'vencen hoy',
                      valor: '2',
                      color: AppColores.ambarDe(context),
                    ),
                  ),
                  const Expanded(
                    child: _MiniMetrica(
                      etiqueta: 'alertas',
                      valor: '13',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppEspacio.lg),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadio.circular),
                child: Row(
                  children: [
                    Expanded(
                      flex: 52,
                      child: Container(
                        height: 8,
                        color: AppColores.error,
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Container(
                        height: 8,
                        color: AppColores.alerta,
                      ),
                    ),
                    Expanded(
                      flex: 13,
                      child: Container(
                        height: 8,
                        color: AppColores.naranja,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'La barra reparte solo estos frentes medidos; '
                'no sustituye al informe del mes.',
                style: AppTexto.secundario,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MetricaPanelOscuro extends StatelessWidget {
  final String etiqueta;
  final String valor;

  const _MetricaPanelOscuro({
    required this.etiqueta,
    required this.valor,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          valor,
          style: AppTexto.conTabulares(
            AppTexto.displayPequeno.copyWith(color: Colors.white),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          etiqueta,
          style: const TextStyle(
            color: AppColores.textoSobreOscuroSuave,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}
