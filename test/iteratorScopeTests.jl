#=
An iterator belongs to its own loop or array constructor (InstNode.addIterator).

Inside a for-loop, the iterators of the loops and array constructors in its body were added to the enclosing loop's
scope, for the statements after them:
- a variable `i` assigned after an inner `for i` was "Assignment to iterator 'i'" (Buildings 13.0.0,
  HeatTransfer.Windows.Functions.glassAbsInteriorIrradiationExteriorShading: 90 of its examples);
- a second array constructor over `j` was "An iterator named 'j' is already declared in this scope".
=#

const ITERATOR_SCOPE_MODEL = """
package IteratorScope
  function g
    input Integer N;
    output Real y;
  protected
    Integer i;
  algorithm
    y := 0;
    for k in 1:2 loop
      i := 1;
      for i in 2:N - 1 loop
        y := y + i;
      end for;
      i := N;
      y := y + i;
    end for;
  end g;

  model M
    parameter Real p = g(4);
    Real x[2];
  equation
    for k in 1:2 loop
      x[k] = sum(j for j in 1:2) + sum(j for j in 1:3) + p * time;
    end for;
  end M;
end IteratorScope;
"""

@testset "an iterator belongs to its own loop" begin
  local fm = OMFrontend.instantiate("IteratorScope.M"; string = ITERATOR_SCOPE_MODEL)
  local flat::String = OMFrontend.toFlatModelica(fm.model, fm.functions)
  #= g(4): each of the two rounds adds 2 + 3 (the inner loop) and 4 (the variable after it) =#
  @test occursin("p = 18.0", flat)
  @test isempty(fm.warnings)
end
