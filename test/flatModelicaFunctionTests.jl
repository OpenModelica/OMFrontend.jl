#=
The flat Modelica of models with functions (found by the general review, 2026-11-09): an external
function (no body) and the function tree of a model with one function (a leaf) or none (empty).
=#

const FLAT_MODELICA_FUNCTIONS = "./Models/FlatModelicaFunctions.mo"

@testset "Flat Modelica of models with functions" begin
  @testset "an external function" begin
    local flat::String = OMFrontend.toFlatModelica(OMFrontend.flattenModel("FlatModelicaFunctions.ExternalFunction",
                                                                           FLAT_MODELICA_FUNCTIONS))
    @test occursin("external \"C\" y = ext_sin(x);", flat)
    @test occursin("public Real y = 'FlatModelicaFunctions.extSin'(time);", flat)
  end

  @testset "the function tree passed separately: $(model)" for (model, fn) in (("OneFunction", "twice"),
                                                                                ("NoFunction", ""))
    local (fm, functions) = OMFrontend.flattenModel("FlatModelicaFunctions." * model, FLAT_MODELICA_FUNCTIONS)
    local flat::String = OMFrontend.toFlatModelica(fm, functions)
    @test occursin("public Real y = ", flat)
    @test isempty(fn) ? !occursin("function", flat) : occursin("function 'FlatModelicaFunctions.$(fn)'", flat)
  end

  #= annotation(inverse(u = cubeRoot(y = y, k = k))) (omc NFFunctionInverse): the function keeps it, typed, the
     inverse function is collected with the model's, and the call of the one-statement function stays a call
     (inlined, a backend solved y = k * x ^ 3 by iteration and not by the inverse; Buildings' flow functions). =#
  @testset "a function's inverse annotation" begin
    local (fm, functions) = OMFrontend.flattenModel("FlatModelicaFunctions.InverseFunction", FLAT_MODELICA_FUNCTIONS)
    local byName = Dict(OMFrontend.Frontend.AbsynUtil.pathString(f.path) => f for f in OMFrontend.cacheToFunctionList(functions))
    local inverses = byName["FlatModelicaFunctions.cube"].inverses
    @test [(i.inputIndex, i.inputName, OMFrontend.Frontend.toString(i.inverseCall)) for i in inverses] ==
          [(1, "u", "FlatModelicaFunctions.cubeRoot(y, k)")]
    @test haskey(byName, "FlatModelicaFunctions.cubeRoot") && isempty(byName["FlatModelicaFunctions.cubeRoot"].inverses)
    @test occursin("y = FlatModelicaFunctions.cube(x, 2.0)", OMFrontend.toString(fm))
  end
end
