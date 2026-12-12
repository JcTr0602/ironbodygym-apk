/// 1.29 (Oleada 5, FB-12) · Buzón del dueño en la
/// principal: lo que espera respuesta del dueño, contado
/// SOLO con datos locales ya presentes en el teléfono —
/// las reservas por responder de la app de Clientes, las
/// solicitudes de adelanto `pendiente` del espejo (que
/// existe desde la 1.12) y las solicitudes de relleno
/// las solicitudes de relleno `pendiente` del espejo de la oleada 4. TRES fuentes
/// obligatorias (ajuste H-08 de Argón): el texto suma
/// las tres y cada parte lleva a su bandeja. Con cero
/// en las tres, el aviso no existe.
///
/// 1.30 (Oleada D2, UI130-33): CUARTA fuente — las
/// transferencias por comprobar del dueño (caso de
/// campo: el pago #191 de Emisley Carpio llevaba un día
/// aplicado y sin comprobar sin que nada lo avisara en
/// la principal). El conteo es 100 % espejo local: el
/// MISMO `ConciliacionService.conteoPorComprobar()` que
/// alimenta la fila de urgencia del Dashboard (buzón y
/// Dashboard nunca discrepan). La parte va AL FINAL,
/// tras rellenos.
///
/// Derivación pura, hermana de `pendientesAtencion`
/// (panel_dueno_atencion.dart): la carga vive en Home
/// (segundo pase, por fuente, como _cargarAtencionDueno)
/// y aquí solo se decide el texto.
library;

/// A qué bandeja lleva cada parte del buzón. Lo
/// resuelve Home.
enum DestinoBuzon { reservas, adelantos, rellenos, conciliaciones }

/// A10-10·j: la etiqueta de cada destino en UN solo sitio —
/// el banner de «sin verificar» y la rejilla leen de aquí
/// (antes los cuatro literales vivían duplicados en
/// [ConteoBuzon.textoSinVerificar] y en cada ParteBuzon).
const Map<DestinoBuzon, String> etiquetasBuzon = {
  DestinoBuzon.reservas: 'Reservas por responder',
  DestinoBuzon.adelantos: 'Adelantos por responder',
  DestinoBuzon.rellenos: 'Solicitudes de relleno de pomos',
  DestinoBuzon.conciliaciones: 'Transferencias por comprobar',
};

/// Una parte no-cero del buzón, con su texto listo.
class ParteBuzon {
  final DestinoBuzon destino;
  final int conteo;
  final String texto;

  /// 1.39 (principal nueva, híbrido): la etiqueta CORTA
  /// de la parte para la rejilla de 2 columnas del Buzón
  /// en la principal — la frase completa ([texto]) no
  /// cabe como rótulo de celda sin recortarse (R16).
  /// Dice lo mismo en las palabras del inventario.
  final String etiqueta;

  /// F3B-41: severidad de la parte para ordenar la bandeja
  /// del Buzón (menor = más urgente primero). Ranking de la
  /// pieza: 0 transferencias por comprobar (dinero ya
  /// cobrado sin verificar), 1 reservas por responder
  /// (un cliente esperando respuesta), 2 adelantos por
  /// responder (dinero solicitado), 3 rellenos de pomos
  /// (operativa interna).
  final int severidad;

  const ParteBuzon({
    required this.destino,
    required this.conteo,
    required this.texto,
    required this.etiqueta,
    this.severidad = 99,
  });
}

/// El conteo del buzón y sus partes visibles.
class ConteoBuzon {
  final int reservas;
  final int adelantos;
  final int rellenos;

  /// 1.30 (D2, UI130-33): transferencias por comprobar.
  final int conciliaciones;

  /// Yunque R5-M1-6: el primer pase terminó con al menos
  /// una fuente leída de verdad. Sin esto, un arranque en
  /// frío con las cuatro lecturas fallidas pintaba lo mismo
  /// que «verificado, nada pendiente» (conteo inicial 0).
  final bool verificado;

  /// 1.39 (Hydrogen H-10, adjudicado): la lectura de CADA
  /// fuente, por separado y pegajosa — una fuente cuenta
  /// como leída desde su primera lectura buena y no
  /// vuelve atrás. [verificado] solo exige UNA; el «al
  /// día» de la portada exige las CUATRO ([todoLeido]):
  /// con 1 éxito de 4 en el primer pase, las otras tres
  /// jamás se leyeron y su cero no es un cero verificado.
  final bool reservasLeida;
  final bool adelantosLeida;
  final bool rellenosLeida;
  final bool conciliacionesLeida;

  /// 1.39 (Hydrogen H-10, adjudicado): el último pase NO
  /// pudo leer esta fuente (la misma disciplina por
  /// fuente de SenalAtencion, SL-3): su conteo es el
  /// último bueno, no un cero leído, y la pantalla lo
  /// nombra en el banner «Buzón sin verificar».
  final bool reservasSinVerificar;
  final bool adelantosSinVerificar;
  final bool rellenosSinVerificar;
  final bool conciliacionesSinVerificar;

  const ConteoBuzon({
    this.reservas = 0,
    this.adelantos = 0,
    this.rellenos = 0,
    this.conciliaciones = 0,
    this.verificado = false,
    this.reservasLeida = false,
    this.adelantosLeida = false,
    this.rellenosLeida = false,
    this.conciliacionesLeida = false,
    this.reservasSinVerificar = false,
    this.adelantosSinVerificar = false,
    this.rellenosSinVerificar = false,
    this.conciliacionesSinVerificar = false,
  });

  /// Las CUATRO fuentes leyeron al menos una vez: solo
  /// entonces el cero del buzón es un cero verificado y
  /// la portada puede afirmar «Mostrador al día».
  bool get todoLeido =>
      reservasLeida &&
      adelantosLeida &&
      rellenosLeida &&
      conciliacionesLeida;

  /// ¿El último pase dejó alguna fuente sin leer?
  bool get sinVerificar =>
      reservasSinVerificar ||
      adelantosSinVerificar ||
      rellenosSinVerificar ||
      conciliacionesSinVerificar;

  /// Qué fuentes no se pudieron consultar en el último
  /// pase, en palabras; '' si todas leyeron.
  String get textoSinVerificar {
    // F2F-13 (107-11/107-12): las fuentes sin verificar se
    // nombran IGUAL que en la rejilla y el texto completo
    // (mismo nombre y mismo verbo por pendiente): antes el
    // banner decía «reservas por responder» donde la
    // rejilla decía «Reservas de suplementos», y «Pomos»
    // salía sin explicar.
    final partes = <String>[
      if (reservasSinVerificar) etiquetasBuzon[DestinoBuzon.reservas]!,
      if (adelantosSinVerificar) etiquetasBuzon[DestinoBuzon.adelantos]!,
      if (rellenosSinVerificar) etiquetasBuzon[DestinoBuzon.rellenos]!,
      if (conciliacionesSinVerificar)
        etiquetasBuzon[DestinoBuzon.conciliaciones]!,
    ];
    return partes.join(' · ');
  }

  int get total =>
      reservas + adelantos + rellenos + conciliaciones;

  /// Con cero en las CUATRO fuentes, el aviso no existe.
  bool get hay => total > 0;

  /// Las partes no-cero, en el orden del plan (reservas,
  /// adelantos, rellenos y, desde la 1.30, conciliaciones
  /// al final), cada una con su gramática.
  List<ParteBuzon> get partes => [
        if (reservas > 0)
          ParteBuzon(
            destino: DestinoBuzon.reservas,
            conteo: reservas,
            texto: reservas == 1
                ? '1 reserva por responder'
                : '$reservas reservas por responder',
            // F2F-13 (107-11): un nombre por pendiente en
            // las tres superficies (rejilla, texto y banner).
            etiqueta: etiquetasBuzon[DestinoBuzon.reservas]!,
            severidad: 1,
          ),
        if (adelantos > 0)
          ParteBuzon(
            destino: DestinoBuzon.adelantos,
            conteo: adelantos,
            texto: adelantos == 1
                ? '1 solicitud de adelanto'
                : '$adelantos solicitudes de adelanto',
            etiqueta: etiquetasBuzon[DestinoBuzon.adelantos]!,
            severidad: 2,
          ),
        if (rellenos > 0)
          ParteBuzon(
            destino: DestinoBuzon.rellenos,
            conteo: rellenos,
            texto: rellenos == 1
                ? '1 solicitud de relleno'
                : '$rellenos solicitudes de relleno',
            // F2F-13 (107-11): «Pomos» explicado: son los
            // pomos de dosis de los entrenadores.
            etiqueta: etiquetasBuzon[DestinoBuzon.rellenos]!,
            severidad: 3,
          ),
        // 1.30 (D2, UI130-33): la cuarta parte va AL
        // FINAL, tras rellenos, con la gramática de la
        // casa (singular/plural por conteo).
        if (conciliaciones > 0)
          ParteBuzon(
            destino: DestinoBuzon.conciliaciones,
            conteo: conciliaciones,
            texto: conciliaciones == 1
                ? '1 transferencia por comprobar'
                : '$conciliaciones transferencias por comprobar',
            etiqueta: etiquetasBuzon[DestinoBuzon.conciliaciones]!,
            severidad: 0,
          ),
      ];

  /// F3B-41: las partes ORDENADAS POR SEVERIDAD (la
  /// bandeja del Buzón se lee de lo más urgente a lo
  /// menos, no en el orden en que las fuentes se cuentan).
  /// [partes] conserva el orden de conteo de siempre para
  /// el texto completo y los demás consumidores.
  List<ParteBuzon> get partesPorSeveridad =>
      [...partes]..sort((a, b) => a.severidad.compareTo(b.severidad));

  /// El texto completo del aviso, con las partes unidas
  /// («2 reservas por responder · 1 solicitud de
  /// adelanto»). Vacío si no hay nada.
  String get textoCompleto =>
      partes.map((p) => p.texto).join(' · ');

  /// 1.39 (principal nueva — DECISIÓN DE JC, 2026-11-22):
  /// la regla E3 de la 1.35 queda SUPERADA. Adelantos y
  /// rellenos SALEN de «Por Decidir» y viven SOLO en el
  /// Buzón: la portada anuncia las CUATRO partes desde
  /// esta tarjeta (con [partes]) y la tarjeta existe con
  /// que UNA parte traiga algo ([hay]). Los getters
  /// `partesPortada`/`hayPortada` de la regla anterior se
  /// retiran: ya nadie reparte la voz entre dos tarjetas.
}
