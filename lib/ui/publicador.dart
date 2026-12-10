/// 1.32 (Oleada 2, Fase 3) — el PUBLICADOR UNIFICADO de
/// comunicados (fusión visual de G-63 + G-64 del plano
/// maestro): una sola pantalla «Publicar a Clientes»
/// donde el dueño escribe y elige con un selector si
/// sale como ANUNCIO DE PORTADA (G-63, la tarjeta de la
/// pantalla principal de la app de Clientes) o como
/// AVISO (G-64, el centro de avisos con su enlace).
/// Acaba con la confusión de nombres entre «Anuncios»
/// y «Avisos» SIN tocar las tablas ni las RPC del
/// servidor: cada segmento sigue siendo su pantalla de
/// siempre, con sus guardas, sus comprobaciones
/// post-fallo y su copia local con sello (Compuerta 3).
///
/// Solo dueño: las dos RPC exigen es_dueno()/es_admin()
/// en el servidor y esta pantalla se protege igual.
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'editor_avisos_clientes.dart';
import 'panel_anuncios.dart';

/// P-GES-68: la puerta del Publicador con TRES desenlaces
/// (antes solo había «Solo el dueño»: sin sesión, isOwner
/// también da false y la pantalla acusaba falta de permiso
/// cuando en realidad la sesión aún no se había resuelto).
enum PuertaPublicador {
  /// Hay sesión y es el dueño: el Publicador abre.
  ok,

  /// Hay sesión y NO es el dueño: sin permiso.
  sinPermiso,

  /// Aún no hay sesión resuelta: no se puede juzgar el
  /// permiso todavía.
  sesionSinResolver,
}

/// La puerta del Publicador. PURA.
PuertaPublicador puertaPublicador({
  required bool haySesion,
  required bool esDueno,
}) {
  if (!haySesion) return PuertaPublicador.sesionSinResolver;
  return esDueno ? PuertaPublicador.ok : PuertaPublicador.sinPermiso;
}

/// P-GES-68: frontera de error de UN segmento del
/// Publicador: si el cuerpo del segmento lanza al
/// construirse, ese segmento muestra su propio aviso y el
/// otro segmento (y la pantalla) siguen vivos. (Los
/// errores profundos del árbol de Flutter los sigue
/// recogiendo el ErrorWidget global de la app: esta
/// frontera cubre la construcción del segmento, que es
/// donde un panel roto tumbaba antes toda la pantalla.)
class _FronteraSegmento extends StatelessWidget {
  final String nombre;
  final Widget hijo;

  const _FronteraSegmento({required this.nombre, required this.hijo});

  @override
  Widget build(BuildContext context) {
    try {
      return hijo;
    } catch (_) {
      return EstadoVacio(
        icono: Icons.error_outline_rounded,
        titulo: 'Esta parte no cargó',
        subtitulo:
            'El apartado de $nombre falló al abrirse. El resto '
            'del Publicador sigue funcionando; vuelve a entrar '
            'para reintentarlo.',
      );
    }
  }
}

class PublicadorScreen extends StatefulWidget {
  /// Segmento inicial: 0 = anuncio de portada,
  /// 1 = aviso a clientes. Los enlaces hondos (la lupa,
  /// el hub de Comunicación) abren directo en Avisos.
  final int segmentoInicial;

  /// Cuerpos inyectables para los tests; null = los
  /// segmentos reales (las dos pantallas embebidas).
  final Widget? cuerpoAnuncios;
  final Widget? cuerpoAvisos;

  const PublicadorScreen({
    super.key,
    this.segmentoInicial = 0,
    this.cuerpoAnuncios,
    this.cuerpoAvisos,
  });

  @override
  State<PublicadorScreen> createState() => _PublicadorScreenState();
}

class _PublicadorScreenState extends State<PublicadorScreen> {
  late int _segmento =
      widget.segmentoInicial == 1 ? 1 : 0;

  // F2G-28: el párrafo que explica el Publicador se enseña
  // hasta el primer uso; después colapsa para siempre
  // (preferencia persistida) y también cede con el teclado.
  bool _explicacionVista = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) {
        setState(() => _explicacionVista =
            prefs.getBool('publicador_explicacion_vista') ?? false);
      }
    });
  }

  void _marcarExplicacionVista() {
    if (_explicacionVista) return;
    setState(() => _explicacionVista = true);
    SharedPreferences.getInstance().then((prefs) =>
        prefs.setBool('publicador_explicacion_vista', true));
  }

  // P-GES-68: un enlace hondo que llega con la pantalla YA
  // montada (p. ej. desde el hub de Comunicación) cambia el
  // segmento: antes segmentoInicial solo se leía al nacer y
  // el enlace caía en el segmento equivocado.
  @override
  void didUpdateWidget(PublicadorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.segmentoInicial != widget.segmentoInicial) {
      setState(
          () => _segmento = widget.segmentoInicial == 1 ? 1 : 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    // P-GES-68: puerta con tres desenlaces — sin permiso,
    // sesión sin resolver (no se acusa de falta de permiso
    // a quien simplemente aún no tiene sesión) y acceso.
    final puerta = puertaPublicador(
      haySesion: AuthService().session != null,
      esDueno: AuthService().isOwner,
    );
    if (puerta != PuertaPublicador.ok) {
      return Scaffold(
        appBar: appBarIron(context, 'Publicar a Clientes'),
        body: puerta == PuertaPublicador.sesionSinResolver
            ? const EstadoVacio(
                icono: Icons.hourglass_top_rounded,
                titulo: 'Resolviendo tu sesión…',
                subtitulo:
                    'Todavía no hay una sesión activa en este '
                    'teléfono. Inicia sesión y vuelve a entrar.',
              )
            : const EstadoVacio(
                icono: Icons.lock_rounded,
                titulo: 'Solo el dueño',
                subtitulo:
                    'Los comunicados a los clientes los publica el dueño.',
              ),
      );
    }
    return Scaffold(
      appBar: appBarIron(context, 'Publicar a Clientes'),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                AppEspacio.md, AppEspacio.lg, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // F2G-28: la explicación vive solo hasta el
                // primer uso y cede cuando el teclado ocupa
                // la pantalla.
                if (!_explicacionVista &&
                    MediaQuery.viewInsetsOf(context).bottom == 0) ...[
                  const Text(
                    'Un solo sitio para hablar con tus '
                    'clientes. El anuncio sale en la portada '
                    'de su app; el aviso llega a su centro '
                    'de avisos.',
                    style: AppTexto.secundario,
                  ),
                  const SizedBox(height: AppEspacio.md),
                ],
                SegmentedButton<int>(
                  style: const ButtonStyle(
                  // F2G-13 (129-14): suelo de 48 dp como el que
                  // por_decidir.dart ya declara.
                  minimumSize:
                      WidgetStatePropertyAll(Size(64, 48)),
                ),
                segments: const [
                    ButtonSegment(
                      value: 0,
                      icon: Icon(Icons.campaign_rounded),
                      label: Text('Anuncio de portada'),
                    ),
                    ButtonSegment(
                      value: 1,
                      icon: Icon(Icons.mark_chat_read_rounded),
                      label: Text('Aviso a clientes'),
                    ),
                  ],
                  selected: {_segmento},
                  onSelectionChanged: (s) {
                    // F2G-28: cambiar de segmento ES el primer
                    // uso — la explicación ya cumplió.
                    _marcarExplicacionVista();
                    setState(() => _segmento = s.first);
                  },
                ),
              ],
            ),
          ),
          // IndexedStack: los dos segmentos quedan
          // montados — cambiar de segmento no pierde lo
          // cargado ni lo tecleado a medias en el otro.
          Expanded(
            child: IndexedStack(
              index: _segmento,
              children: [
                // P-GES-68: cada segmento con su frontera
                // de error propia.
                _FronteraSegmento(
                  nombre: 'anuncios',
                  hijo: widget.cuerpoAnuncios ??
                      const PanelAnunciosScreen(embebida: true),
                ),
                _FronteraSegmento(
                  nombre: 'avisos',
                  hijo: widget.cuerpoAvisos ??
                      const EditorAvisosClientesScreen(
                          embebida: true),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
