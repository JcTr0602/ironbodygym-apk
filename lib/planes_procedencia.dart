/// P-GES-70 (Gestión 1.48, F-CON): procedencia del borrador
/// de IA y huecos de la vista previa de planes, como reglas
/// puras.
///
/// La tarjeta del borrador dice en TRES líneas lo que trae:
/// texto, macros (del borrador / no trae / parciales con las
/// que faltan nombradas) y objetivo. La vista previa caza los
/// huecos ANTES de guardar nombrándolos, no tras el rebote.
library;

/// Nombres de los macros que faltan, en orden de la ficha.
List<String> macrosFaltantes(
    {int? kcal, int? proteinaG, int? carbosG, int? grasasG}) {
  return [
    if (kcal == null) 'kcal',
    if (proteinaG == null) 'proteína',
    if (carbosG == null) 'carbohidratos',
    if (grasasG == null) 'grasas',
  ];
}

/// Las tres líneas de procedencia del borrador de IA.
/// [traeMacros] = el servidor devuelve las claves de macros
/// (aunque vengan a null); sin esa marca no se afirma nada
/// sobre macros del borrador.
List<String> lineasProcedenciaBorrador({
  required bool traeTexto,
  required bool traeMacros,
  int? kcal,
  int? proteinaG,
  int? carbosG,
  int? grasasG,
  required String objetivo,
}) {
  final faltan = macrosFaltantes(
      kcal: kcal, proteinaG: proteinaG, carbosG: carbosG, grasasG: grasasG);
  final lineaMacros = !traeMacros
      ? 'Macros: el borrador no trae macros'
      : faltan.length == 4
          ? 'Macros: el borrador no trae macros'
          : faltan.isEmpty
              ? 'Macros: del borrador'
              : 'Macros: parciales del borrador — faltan ${faltan.join(', ')}';
  return [
    traeTexto
        ? 'Texto: del borrador de IA'
        : 'Texto: sin texto del borrador',
    lineaMacros,
    objetivo.trim().isEmpty
        ? 'Objetivo: el borrador no trae objetivo'
        : 'Objetivo: ${objetivo.trim()}',
  ];
}

/// Huecos que la vista previa debe nombrar antes de guardar:
/// objetivo vacío y cada macro que falta (por nombre).
List<String> huecosDelPlan({
  required String objetivo,
  int? kcal,
  int? proteinaG,
  int? carbosG,
  int? grasasG,
}) {
  return [
    if (objetivo.trim().isEmpty) 'El objetivo está vacío',
    for (final m in macrosFaltantes(
        kcal: kcal, proteinaG: proteinaG, carbosG: carbosG, grasasG: grasasG))
      'Falta el macro: $m',
  ];
}
