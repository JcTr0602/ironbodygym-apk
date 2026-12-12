// 1.50 A8a-19: costos no finitos o no positivos se rechazan
// en la capa de servicio, antes de encolar.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/servicios.dart';

void main() {
  test('reponerAguaServicio rechaza NaN e Infinity', () async {
    await expectLater(
      reponerAguaServicio(cantidad: 1, costoUnitario: double.nan),
      throwsException,
    );
    await expectLater(
      reponerAguaServicio(cantidad: 1, costoUnitario: double.infinity),
      throwsException,
    );
    await expectLater(
      reponerAguaServicio(cantidad: 1, costoUnitario: 0),
      throwsException,
    );
  });

  test('abrirBoteServicio rechaza costoBote no finito/no positivo',
      () async {
    await expectLater(
      abrirBoteServicio(
          suplementoId: 1, dosisRendimiento: 10, costoBote: double.nan),
      throwsException,
    );
    await expectLater(
      abrirBoteServicio(
          suplementoId: 1,
          dosisRendimiento: 10,
          costoBote: double.negativeInfinity),
      throwsException,
    );
    await expectLater(
      abrirBoteServicio(
          suplementoId: 1, dosisRendimiento: 10, costoBote: -5),
      throwsException,
    );
  });
}
