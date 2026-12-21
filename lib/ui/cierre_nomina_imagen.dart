/// 1.28 (M3-C3): la foto del cierre de nómina como imagen
/// con marca, para compartir. Es un resumen FIJO (fondo
/// oscuro de marca, se comparta en claro o en oscuro): la
/// cabecera lleva el logo y el wordmark de Iron Body, cada
/// entrenador su desglose y el total a pagar del mes. Los
/// números llegan YA calculados de la foto única de la
/// pantalla de Nómina (misma fuente que pinta la pantalla):
/// esta imagen no recalcula nada por su cuenta.
/// 1.36 (136-263): EXCEPCIÓN «salida-imagen» DELIMITADA:
/// este archivo pinta el lienzo que se COMPARTE como
/// imagen (papel fijo, no tema de la app): sus literales
/// son el papel de la imagen y viven SOLO dentro de la
/// zona de pintado del lienzo. Ningún widget de pantalla
/// puede nacer aquí ni consumir estos valores fuera.
/// 1.37 (CAMPO-G7): la tarjeta se reordena como PÓSTER —
/// el logo COMPLETO en su pastilla (antes una caja de
/// 46×46 con cover lo enseñaba recortado: «ON BODY G…»),
/// el desglose en FILAS alineadas concepto/importe (antes
/// una línea corrida con «·»), las filas en cero fuera,
/// el estado como sello junto al nombre y el neto UNA
/// sola vez como cifra protagonista (antes salía en el
/// bloque y repetido en el pie). Solo composición: los
/// datos y los cálculos no cambian.
library;

import 'package:flutter/material.dart';

import '../negocio.dart' show fmtMonto;
import 'diseno.dart' show AppColores, AppEspacio, AppRadio;
import 'tarjeta_imagen.dart';

/// Una fila de la foto: el desglose de un entrenador.
class FilaCierreNomina {
  const FilaCierreNomina({
    required this.nombre,
    required this.base,
    required this.bono,
    required this.comision,
    required this.adelantos,
    required this.deuda,
    required this.neto,
    required this.liquidada,
    this.pendienteSync = false,
  });

  final String nombre;
  final double base;
  final double bono;
  final double comision;
  final double adelantos;
  final double deuda;
  final double neto;
  final bool liquidada;

  /// 1.39 (Argón M5-10): la liquidación existe SOLO en este
  /// teléfono (su op sigue en cola): el sello no puede decir
  /// «✓ Liquidada» como un hecho consumado — dice
  /// «Pendiente de sincronizar».
  final bool pendienteSync;
}

/// Yunque R5-M8-2: el total «A PAGAR» de la imagen excluye
/// a los ya liquidados (su neto ya se pagó). PURO.
double totalAPagarCierre(List<FilaCierreNomina> filas) =>
    filas.fold<double>(0, (s, f) => s + (f.liquidada ? 0 : f.neto));

class ImagenCierreNomina extends StatelessWidget {
  const ImagenCierreNomina({
    super.key,
    required this.mesEtiqueta,
    required this.filas,
    required this.generadoEtiqueta,
    this.individual = false,
  });

  /// 'Octubre de 2026'.
  final String mesEtiqueta;
  final List<FilaCierreNomina> filas;

  /// 1.36 CAMPO C-2: foto de UN solo entrenador. Misma
  /// marca y formato que la conjunta; cambia el total:
  /// pasa a ser SU neto (la conjunta suma «a pagar» y
  /// excluye a los ya liquidados; la individual es el
  /// resumen personal de ese entrenador, cobrado o no).
  final bool individual;

  /// 'Generada el 31 de octubre de 2026'.
  final String generadoEtiqueta;

  // 1.35 (UX-07): el fondo de la plantilla única
  // «tarjeta Iron Body» — el grafito de los tokens
  // (antes un literal propio #1C1C1F).
  static const _fondo = AppColores.grafitoTactico;
  // 1.35 (UI-18): el naranja de marca, desde el token
  // (antes #FF6B00, un naranja viejo).
  static const _naranja = AppColores.naranja;
  static const _textoSuave = Color(0xFFB9B9BE);
  static const _linea = Color(0xFF333338);

  @override
  Widget build(BuildContext context) {
    // 1.36 (136-307/317): la imagen que sale por WhatsApp
    // se compone IGUAL en cualquier teléfono: el lienzo
    // aísla el TextScaler del sistema.
    return MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.noScaling),
      child: Builder(builder: _contenido),
    );
  }

  Widget _contenido(BuildContext context) {
    // Yunque R5-M8-2: «TOTAL A PAGAR» suma solo a quien NO
    // está liquidado (ya cobró: no es «a pagar»), el mismo
    // criterio que netoTotalDueno de la foto de nómina.
    // 1.36 CAMPO C-2: en la individual el total es el neto
    // del entrenador de la foto, esté liquidado o no.
    // 1.37 CAMPO-G7: en la individual ese total YA es el
    // neto del bloque (la fila protagonista): el pie no lo
    // repite. La conjunta sí cierra con su TOTAL A PAGAR
    // (una cifra distinta de cada neto individual).
    final total = individual
        ? filas.fold<double>(0, (s, f) => s + f.neto)
        : totalAPagarCierre(filas);
    // SL-5B G07-10: el ancho es min(340, pantalla −
    // márgenes): a 360 dp la imagen medía 340 fijos y
    // el diálogo la recortaba al prepararla para
    // compartir; ahora cabe entera con su margen.
    final ancho =
        (MediaQuery.sizeOf(context).width - 32).clamp(0.0, 340.0);
    return Container(
      width: ancho,
      decoration: BoxDecoration(
        color: _fondo,
        borderRadius: BorderRadius.circular(AppRadio.lg),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Cabecera con la marca: el logo COMPLETO en su
          // pastilla clara (el asset es cuadrado e incluye
          // el wordmark: con contain no se recorta nada),
          // y debajo el título del cierre con su mes.
          Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            decoration: const BoxDecoration(
              // 1.35 (UX-07): la cabecera de la plantilla
              // — grafito con la línea de luz naranja al
              // pie.
              color: AppColores.pizarra,
              border: Border(
                bottom:
                    BorderSide(color: AppColores.naranja, width: 2),
              ),
              borderRadius:
                  BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: 92,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppEspacio.md, vertical: 6),
                  child: Image.asset(
                    'assets/logo.jpg',
                    fit: BoxFit.contain,
                    // 1.49 (A9e-06): decodificación acotada a
                    // la altura pintada (92 px × 3 de margen
                    // de densidad): antes el logo se
                    // decodificaba a resolución completa en
                    // cada apertura del diálogo de foto.
                    cacheHeight: 276,
                    // P-GES-33 (GES-060 A-12): si el asset
                    // falla, el papel lleva el wordmark en
                    // texto — nunca una pastilla vacía.
                    errorBuilder: (c, e, s) => const Center(
                      child: Text(
                        'IRON BODY GYM',
                        style: TextStyle(
                          color: AppColores.grafitoTactico,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'CIERRE DE NÓMINA',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  mesEtiqueta,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFFFE3CC),
                    fontSize: 12.5,
                  ),
                ),
                // P-GES-33 (B13-P17 · GES-060): el papel
                // dice su ALCANCE en la propia imagen — una
                // foto de un solo entrenador no se puede
                // confundir con la conjunta del mes.
                const SizedBox(height: 2),
                Text(
                  individual
                      ? (filas.isEmpty
                          ? 'Foto individual'
                          : 'Foto individual · solo '
                              '${filas.first.nombre}')
                      : 'Foto conjunta · todos los entrenadores',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: _textoSuave,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < filas.length; i++) ...[
                  if (i > 0)
                    const Divider(color: _linea, height: 26),
                  _bloque(filas[i]),
                ],
                // P-GES-33 (GES-060 A-03): sin filas, la
                // conjunta no imprime un «TOTAL A PAGAR
                // 0 CUP» con fecha y pie como si hubiera
                // cierre: dice que no hay nómina que mostrar.
                if (!individual && filas.isEmpty)
                  const Text(
                    'Sin nómina que mostrar en esta foto.',
                    style:
                        TextStyle(color: _textoSuave, fontSize: 12.5),
                  ),
                if (!individual && filas.isNotEmpty) ...[
                  const Divider(color: _linea, height: 26),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'TOTAL A PAGAR',
                          style: TextStyle(
                            color: _textoSuave,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                      Text(
                        '${fmtMonto(total)} CUP',
                        style: const TextStyle(
                          color: _naranja,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  generadoEtiqueta,
                  style: const TextStyle(
                      color: Color(0xFF7A7A80), fontSize: 11),
                ),
                // 1.32 (Fase 3): el pie firmado único de
                // las tarjetas en imagen (plano §6): la
                // línea oficial y el 58191577 visibles
                // en la propia foto. Sin wordmark: la
                // cabecera ya lo lleva.
                const Divider(color: _linea, height: 26),
                const PieTarjetaImagen(
                  colorPrincipal: Colors.white,
                  colorSuave: _textoSuave,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Una fila del desglose: concepto a la izquierda,
  /// importe alineado a la derecha. Las filas en cero
  /// NO nacen (regla de Jc): el bloque solo enseña los
  /// conceptos que mueven el neto de este entrenador.
  Widget _filaConcepto(String concepto, String importe) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              concepto,
              style: const TextStyle(
                  color: _textoSuave, fontSize: 13),
            ),
          ),
          Text(
            importe,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _bloque(FilaCierreNomina f) {
    // 1.36 H-B3 (136-805): el bono negativo es un
    // DESCUENTO y se rotula como tal — «Bono -500» se
    // leía ambiguo junto a los adelantos con su signo.
    final conceptos = <(String, String)>[
      if (f.base != 0) ('Base', '${fmtMonto(f.base)} CUP'),
      if (f.bono > 0) ('Bono', '+${fmtMonto(f.bono)} CUP'),
      if (f.bono < 0) ('Descuento', '−${fmtMonto(-f.bono)} CUP'),
      // 1.39 (Argón M5-08): la comisión negativa no pinta
      // «+-100» y los adelantos negativos son una
      // DEVOLUCIÓN que suma, no un descuento.
      if (f.comision != 0)
        (
          'Comisión',
          f.comision > 0
              ? '+${fmtMonto(f.comision)} CUP'
              : '−${fmtMonto(-f.comision)} CUP'
        ),
      if (f.adelantos != 0)
        f.adelantos < 0
            ? ('Devolución de adelanto', '+${fmtMonto(-f.adelantos)} CUP')
            : ('Adelantos', '−${fmtMonto(f.adelantos)} CUP'),
      if (f.deuda != 0) ('Deuda', '−${fmtMonto(f.deuda)} CUP'),
    ];
    // 20×20 T3 · S08-73: un entrenador con TODOS los
    // conceptos en cero se OMITE de la foto — antes
    // quedaban su sello, un Divider huérfano y un
    // «Neto 0 CUP» ocupando el cierre.
    if (conceptos.isEmpty && f.neto == 0) {
      return const SizedBox.shrink();
    }
    // 1.39 (Argón M5-10): liquidada pero aún en cola = ámbar
    // y «Pendiente de sincronizar», no el verde consumado.
    final colorEstado = f.liquidada && !f.pendienteSync
        ? const Color(0xFF4ADE80)
        : const Color(0xFFFBBF24);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                f.nombre,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            // El estado como SELLO junto al nombre (antes
            // texto suelto flotando a la derecha).
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.sm, vertical: 3),
              decoration: BoxDecoration(
                color: colorEstado.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(AppRadio.circular),
              ),
              child: Text(
                f.liquidada
                    ? (f.pendienteSync
                        ? 'Pendiente de sincronizar'
                        : '✓ Liquidada')
                    : 'Sin liquidar',
                style: TextStyle(
                  color: colorEstado,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final (concepto, importe) in conceptos)
          _filaConcepto(concepto, importe),
        const Divider(color: _linea, height: 18),
        // El neto cierra el bloque, UNA sola vez. En la
        // individual ES la cifra protagonista de la foto
        // («NETO A PAGAR», naranja grande); en la conjunta
        // es la fila de cierre de cada entrenador y el
        // protagonista del conjunto es el TOTAL del pie.
        // 1.39 (G-A-24): si la fila ya está liquidada, la
        // foto dice «NETO» sin «A PAGAR» — junto al sello
        // «✓ Liquidada», «A PAGAR» invitaba a pagar dos
        // veces.
        if (individual)
          Row(
            children: [
              Expanded(
                child: Text(
                  f.liquidada ? 'NETO' : 'NETO A PAGAR',
                  style: TextStyle(
                    color: _textoSuave,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              Text(
                '${fmtMonto(f.neto)} CUP',
                style: const TextStyle(
                  color: _naranja,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          )
        else
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Neto',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '${fmtMonto(f.neto)} CUP',
                // F2B-14: el neto se pinta IGUAL en la foto
                // individual y en la conjunta (naranja de
                // cierre), no blanco en una y naranja en otra.
                style: const TextStyle(
                  color: _naranja,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
      ],
    );
  }
}
