function _flattenFM_replaceable(model::String, file::String)
  local sp = OMFrontend.parseFile(file)
  local scode = OMFrontend.translateToSCode(sp)
  return OMFrontend.instantiateSCodeToFM(model, scode)
end

const _REPL_PKG_FILE = "./Models/ReplaceablePkgTest.mo"

@testset "Replaceable package: simple partial-extends" begin
  (fm, _) = _flattenFM_replaceable("ReplaceablePkgTest", _REPL_PKG_FILE)
  local s = OMFrontend.toString(fm)
  @test occursin("p_start", s)
  @test occursin("T_start", s)
end

@testset "Replaceable package: abstract function + abstract type (Buildings pattern)" begin
  (fm, _) = _flattenFM_replaceable("HeaterDryAir", _REPL_PKG_FILE)
  local s = OMFrontend.toString(fm)
  @test occursin("h_start", s)
end

@testset "Replaceable partial function called via partial default is rejected (OMC parity)" begin
  # UsePartialDefault calls P.compute where P is left at its partial default
  # (AbstractFnPkg2) and never redeclared, so compute is a partial function.
  # This is invalid Modelica; OMC rejects it with "P is partial, name lookup
  # is not allowed in partial classes." The frontend must reject it too.
  @test_throws MetaModelica.MetaModelicaGeneralException _flattenFM_replaceable(
    "UsePartialDefault", _REPL_PKG_FILE)
end

@testset "A redeclared function per component" begin
  #= Two pumps redeclare the function each with its own coefficients: the functions had one name, that of the
     redeclaration's class, and one of them served both. The redeclaration's modifiers go before the original's (its
     0s stood). ModelicaTest TestWaterPumpCharacteristics, TestWaterPumpDCMotorHeatTransfer =#
  local program = OMFrontend.OpenModelicaParser.Modelica"""
    package Redeclared
      function line
        input Real u;
        input Real k[:];
        output Real y;
      algorithm
        y := u * sum(k);
      end line;

      model Pump
        replaceable function characteristic = line(k = {0, 0});
        Real y = characteristic(time);
      end Pump;

      model Pumps
        Pump two(redeclare function characteristic = line(k = {1, 2}));
        Pump three(redeclare function characteristic = line(k = {1, 2, 3}));
        Pump own;
        Pump last(redeclare function characteristic = line(final k = {4}));
      end Pumps;
    end Redeclared;
  """
  local (fm, cache) = OMFrontend.instantiateSCodeToFM("Redeclared.Pumps", OMFrontend.translateToSCode(program))
  local s::String = OMFrontend.toString(fm)
  @test occursin("two.characteristic(time, {1.0, 2.0})", s)
  @test occursin("three.characteristic(time, {1.0, 2.0, 3.0})", s)
  @test occursin("own.characteristic(time, {0.0, 0.0})", s)
  @test occursin("last.characteristic(time, {4.0})", s)
  local names::Vector{String} =
    String[OMFrontend.Frontend.AbsynUtil.pathString(f.path) for f in OMFrontend.cacheToFunctionList(cache)]
  @test allunique(names) && count(endswith(".characteristic"), names) == 4
end
