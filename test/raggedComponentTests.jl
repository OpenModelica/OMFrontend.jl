#= Arrays of components whose dimensions differ per element: a structural if-condition evaluated per element (omc
   1.27.1 selects no branch when typing; a condition differing between the elements kept the if-expression), the
   flattened equations' references of each element's own size. Models/RaggedComponents.mo. =#
const _RAGGED_FILE = "./Models/RaggedComponents.mo"

@testset "a structural if-condition that differs per element of an array of components" begin
  (fm, _) = flattenFM("RaggedComponents.ConditionPerElement", _RAGGED_FILE)
  local flat = OMFrontend.toString(fm)
  for v in ("lay[1].T[2]", "lay[2].T[1]", "lay[3].T[2]")
    @test occursin(v, flat)
  end
  @test !occursin("lay[2].T[2]", flat)
  #= one equation per state: 2 + 1 + 2 =#
  @test count("der(", flat) == 5
end

@testset "the same condition in every element: the branch selected" begin
  (fm, _) = flattenFM("RaggedComponents.ConditionAllEqual", _RAGGED_FILE)
  local flat = OMFrontend.toString(fm)
  @test occursin("lay[1].T[2]", flat) && occursin("lay[2].T[2]", flat)
  @test count("der(", flat) == 4
end

@testset "arrays kept: a ragged array of components flattened element by element" begin
  #= no array of T over the elements (`Real[3, {2, 1, 2}] lay.T`, "dimension size unknown" in the backend): each
     element's variables and equations scalarized, as the scalarizing flatten writes them (`_flattenRaggedArray`) =#
  local scode = OMFrontend.translateToSCode(OMFrontend.parseFile(_RAGGED_FILE))
  local (fm, _) = OMFrontend.instantiateSCodeToFM("RaggedComponents.ConditionPerElement", scode; scalarize = false)
  local flat = OMFrontend.toString(fm)
  local names::Vector{String} = [OMFrontend.Frontend.toString(v.name) for v in fm.variables]
  @test sort(filter(n::String -> occursin(".T[", n), names)) ==
        ["lay[1].T[1]", "lay[1].T[2]", "lay[2].T[1]", "lay[3].T[1]", "lay[3].T[2]"]
  @test count("der(", flat) == 5 && occursin("der(lay[2].T[1]) = -lay[2].T[1]", flat)
end

@testset "arrays kept: a ragged array of components inside an array of components" begin
  #= Buildings' conExtWin[n] with opa.lay[nLay] (FanCoils.FourPipe, DualFanDualDuct.ClosedLoop): the enclosing array
     element by element too (`RaggedInsideVectorizedArray`); an if-condition on a record field that does not
     evaluate kept (`not {{false, false, false}}[2, 2]`, Typing); an attribute and a binding that do not expand at
     the element's subscripts (`start = if ... then fill(...)`, `m[nSta] = fill(...)`, Scalarize) =#
  local scode = OMFrontend.translateToSCode(OMFrontend.parseFile(_RAGGED_FILE))
  local (fm, _) = OMFrontend.instantiateSCodeToFM("RaggedComponents.RaggedInVectorized", scode; scalarize = false)
  local flat = OMFrontend.toString(fm)
  local names::Vector{String} = [OMFrontend.Frontend.toString(v.name) for v in fm.variables]
  @test sort(filter(n::String -> occursin(".T[", n), names)) ==
        ["wal[1].lay[$(l)].T[$(i)]" for (l, n) in ((1, 3), (2, 2), (3, 3)) for i in 1:n]
  @test count(n::String -> occursin(".m[", n), names) == 8
  @test occursin("wal[1].lay[2].y = wal[1].lay[2].T[1];", flat) && occursin("wal[1].lay[3].y = wal[1].lay[3].T[1] + 1.0;", flat)
end

@testset "arrays kept: per element of the enclosing array, a number of layers and a condition" begin
  #= a structural binding that does not evaluate over the enclosing array (`1:{3, 1}`, Buildings' conPar[2]) and a
     condition that is an array there (Buildings' FFD rooms): the enclosing array element by element =#
  local scode = OMFrontend.translateToSCode(OMFrontend.parseFile(_RAGGED_FILE))
  local (fm, _) = OMFrontend.instantiateSCodeToFM("RaggedComponents.LayersPerElement", scode; scalarize = false)
  local names::Vector{String} = [OMFrontend.Frontend.toString(v.name) for v in fm.variables]
  @test sort(filter(n::String -> occursin(".T[", n), names)) ==
        [["wal[1].lay[$(l)].T[$(i)]" for (l, n) in ((1, 3), (2, 2), (3, 3)) for i in 1:n]; ["wal[2].lay[1].T[1]", "wal[2].lay[1].T[2]"]]
  (fm, _) = OMFrontend.instantiateSCodeToFM("RaggedComponents.ConditionPerOuterElement", scode; scalarize = false)
  names = [OMFrontend.Frontend.toString(v.name) for v in fm.variables]
  @test filter(n::String -> occursin("Q_flow", n), names) == ["wal[1].Q_flow"]
end
