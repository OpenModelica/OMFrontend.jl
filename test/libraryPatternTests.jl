#=
Patterns of other libraries (Buildings 13.0.0) that the frontend did not take, one small model each.

- IteratorScope: an iterator belongs to its own loop (InstNode.addIterator). Inside a for-loop the iterators of the
  loops and array constructors in its body were added to the enclosing loop's scope: a variable `i` assigned after
  an inner `for i` was "Assignment to iterator 'i'" (glassAbsInteriorIrradiationExteriorShading).
- FunctionParameter: a function's protected parameter bound to its inputs has no value before the call
  (Typing.typeIfExpression): an if-expression over it was evaluated to select its branch, "Constant r.v is used
  without having been given a value" (Fluid.Movers getPeak).
- RaggedLayers: a size that differs between the elements of an array of components, in `zeros(nSta)` and in an
  array constructor's range `1:nSta` (BuiltinCall.typeFillCall2, Ceval._valueDimensionCount): each element its own
  (HeatTransfer.Conduction.SingleLayer in MultiLayer).
- RemovedByCondition: inside a component its condition removes, a binding that fits no size and a connection to it
  are no errors (Typing._removedByCondition!, Typing._connectorRemoved): the rooms'
  `bouConExt(nCon = nConExt, conPar = datConExt) if haveConExt` with `datConExt[max(1, nConExt)]`.
- NestedSizes: a size read from a record of the enclosing array's elements, `layers.nSta[i]`, `sum(layers.nSta)`
  and the range `1:nLay` in `Multi con[2](layers = {c1, c2})`, is each construction's own
  (Ceval._enclosingDimensionsKept, _overEnclosingElements, _mapOverIterations, evalRange): every construction had
  the first one's sizes, "Subscript '3' for dimension 1 (size = 2) of T is out of bounds", or "evalRangeExp got
  invalid arguments (1, {1, 2})" (HeatTransfer.Conduction.MultiLayer in the rooms' arrays of constructions).
- ConstrainingFinal: `redeclare replaceable X c constrainedby C(final k = ...)`: the constraining modifier comes
  with the redeclare and is not merged from the redeclaring element again (Inst.instComponentDef): "Trying to
  override final element k" by its own modifier (the reversible machines' safCtrPar, the ETS' conSup).
- ElementRecords: a record of one element of an array of components, made from its fields (`per.pressure` of
  `Mover pum[2](m = {1, 2})`, V = m * {0, 1, 2}), is that element's (Ceval._recordOverEnclosing, makeComponentBinding,
  subscriptEvaluatedBinding2): one record of every pump's values, kept for all, gave "got non-record binding
  {peak(...), peak(...)}" or the first pump's values for every pump (the movers' `eff(per(pressure = if ...))`).
- DeducedSize: `B bui[2](Q = {Q1, Q2})` with `Real Q[:, :]`: Q's sizes are those of the array's elements
  (Typing.typeArrayDim2): "Dimension 1 of Q could not be deduced from the component's binding equation" (the
  steam loads' `QHeaLoa`).
- BusArrays: a connect of arrays to an element not declared in its expandable connector, `connect(src.y, bus.a)`
  with src[2] and bus[2]: kept whole until the connector is augmented (Connections.collect, omc makeConnections),
  then each bus its own scalar `a` (ExpandableConnectors.makeVirtualConnector, updateUndeclaredConnection); the
  elements reach a bus connected to one of them (`connect(bus[1], b1)`). A MatchFailure before (the Templates'
  `busTer[nVAV]`).
  ElementOfVector: an element of a vector connected to an element not declared in the bus, `connect(bus.m,
  ex.u[1])`, is a scalar in the bus (makeVirtualConnector: the node of `u` its type); the connection to another bus
  was `bus.m[1] = a.bus.m[1]` (the reversible chillers' `connect(sigBus.mEvaMea_flow, extBusSig[5].u[1])`).
- RecordArray: the value of an array of records without a binding of its own is one record per element, of that
  element's fields (Ceval.makeComponentBinding); every element had the fields' whole arrays, "got non-record
  binding" for a record field and an array bound to a scalar field (the rooms' `air(datConPar = datConPar)`).
=#

const LIBRARY_PATTERNS = """
package LibraryPatterns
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

  package FunctionParameter
    record R
      parameter Real v[:];
      parameter Real w[size(v, 1)];
    end R;

    record Peak
      Real a;
      Real b;
    end Peak;

    function interpolate
      input Real x;
      input Real xSup[:];
      input Real ySup[size(xSup, 1)];
      output Real y;
    algorithm
      y := ySup[1] + (x - xSup[1]) * (ySup[2] - ySup[1]) / (xSup[2] - xSup[1]);
    end interpolate;

    function peak "Protected parameters of a function bound to its inputs, one through a call"
      input R r;
      output Peak p;
    protected
      parameter Integer n = size(r.v, 1);
      parameter Real half = if max(r.v) < 1e-6 then 0 else r.v[n] / 2;
      parameter Real atHalf = if max(r.v) < 1e-6 then 0 else interpolate(x = half, xSup = r.v, ySup = r.w);
      Real s[n];
    algorithm
      s := r.v;
      p.a := half;
      p.b := atHalf + s[1];
    end peak;

    model M
      parameter R r(v = {1.0, 2.0, 4.0}, w = {10.0, 20.0, 40.0});
      final parameter Peak p = peak(r);
      Real y = p.b * time;
    end M;
  end FunctionParameter;

  package RaggedLayers
    model Layer
      parameter Integer nSta = 2;
      parameter Real z[nSta] = zeros(nSta);
      Real T[nSta](start = {1.0 * i for i in 1:nSta});
    equation
      der(T) = z - T;
    end Layer;

    model M
      Layer lay[2](nSta = {2, 3});
    end M;
  end RaggedLayers;

  package RemovedByCondition
    connector C
      Real v;
      flow Real i;
    end C;

    model Sub
      parameter Integer n;
      parameter Real a[n];
      C c[n];
    equation
      c.i = a .* c.v;
    end Sub;

    model M
      parameter Integer n = 0;
      parameter Real a[max(1, n)] = fill(1.0, max(1, n));
      Sub sub(n = n, a = a) if n > 0;
      C c[max(1, n)];
    equation
      connect(sub.c, c);
      c.v = fill(time, max(1, n));
    end M;
  end RemovedByCondition;

  package NestedSizes
    model Layer
      parameter Integer nSta2 = 2;
      final parameter Integer nSta = max(nSta2, 2);
      Real T[nSta];
    equation
      der(T) = -T;
    end Layer;

    record Construction
      parameter Integer nLay = 1;
      parameter Integer nSta[nLay];
    end Construction;

    model Multi
      parameter Construction layers;
      parameter Integer nLay = layers.nLay;
      Layer lay[nLay](final nSta2 = {layers.nSta[i] for i in 1:nLay});
      Real T[sum(layers.nSta)];
    equation
      for i in 1:nLay loop
        for j in 1:layers.nSta[i] loop
          T[sum(layers.nSta[k] for k in 1:i - 1) + j] = lay[i].T[j];
        end for;
      end for;
    end Multi;

    model M
      parameter Construction c1(nLay = 1, nSta = {2}), c2(nLay = 2, nSta = {3, 2});
      Multi con[2](layers = {c1, c2});
    end M;
  end NestedSizes;

  package ConstrainingFinal
    record Generic
      parameter Real a = 1;
      parameter Real b = 2;
    end Generic;

    record Special
      extends Generic(b = 3);
    end Special;

    model Base
      replaceable parameter Generic par constrainedby Generic;
      Real x = par.a * par.b * time;
    end Base;

    model M
      parameter Real k = 7;
      extends Base(redeclare replaceable Special par constrainedby Generic(final a = k));
    end M;
  end ConstrainingFinal;

  package ElementRecords
    record Curve
      parameter Real V[:];
      parameter Real dp[size(V, 1)];
    end Curve;

    record Peak
      Real V;
      Real dp;
    end Peak;

    function getPeak
      input Curve c;
      output Peak p;
    algorithm
      p.V := c.V[2];
      p.dp := c.dp[2];
    end getPeak;

    record Per
      parameter Curve pressure(V = {0, 1}, dp = {1, 0});
      final parameter Real V_max = pressure.V[size(pressure.V, 1)];
      final parameter Peak peak = if V_max > 0 then getPeak(pressure) else Peak(V = V_max / 2, dp = 1);
    end Per;

    model Eff
      parameter Per per;
      final parameter Real V_max = per.V_max;
    end Eff;

    model Mover
      parameter Real m = 1;
      parameter Per per(pressure(V = m * {0, 1, 2}, dp = {2, 1, 0}));
      Eff eff(per(final pressure = if per.V_max > 0 then per.pressure else per.pressure));
      Real x = eff.per.peak.V * eff.V_max * time;
    end Mover;

    model M
      Mover pum[2](m = {1, 2});
    end M;
  end ElementRecords;

  package DeducedSize
    model B
      parameter Real Q[:, :] = fill(0.0, 0, 2);
      Real x = sum(Q) * time;
    end B;

    model M
      parameter Real Q1[:, :] = [0, 1; 2, 3; 4, 5];
      parameter Real Q2[:, :] = [0, 2; 2, 4; 4, 6];
      B bui[2](Q = {Q1, Q2});
    end M;
  end DeducedSize;

  package BusArrays
    connector RealOutput = output Real;
    connector RealInput = input Real;

    expandable connector Bus
    end Bus;

    block Src
      RealOutput y = time;
    end Src;

    block Sink
      RealInput u;
    end Sink;

    model M
      Bus bus[2];
      Bus b1;
      Src src[2];
      Sink snk;
    equation
      connect(src.y, bus.a);
      connect(bus[1], b1);
      connect(b1.a, snk.u);
    end M;

    block Extractor
      RealInput u[2];
    end Extractor;

    model Inner
      Bus bus;
      Extractor ex;
    equation
      connect(bus.m, ex.u[1]);
      ex.u[2] = 1;
    end Inner;

    model ElementOfVector
      Bus bus;
      Inner a;
      Src src;
    equation
      connect(bus, a.bus);
      connect(src.y, bus.m);
    end ElementOfVector;
  end BusArrays;

  package RecordArray
    record Layer
      parameter Real d = 1;
    end Layer;

    record Construction
      parameter Layer lay;
      parameter Real A = 1;
    end Construction;

    model Air
      parameter Integer n = 1;
      parameter Construction dat[n];
      Real x = dat[2].A * dat[3].lay.d * time;
    end Air;

    model M
      parameter Layer l1(d = 1), l2(d = 2), l3(d = 3);
      parameter Construction dat[3](lay = {l1, l2, l3}, A = {10, 20, 30});
      Air air(final n = 3, final dat = dat);
    end M;
  end RecordArray;
end LibraryPatterns;
"""

@testset "patterns of other libraries" begin
  local flat = (model::String) -> begin
    local fm = OMFrontend.instantiate("LibraryPatterns." * model; string = LIBRARY_PATTERNS)
    (OMFrontend.toFlatModelica(fm.model, fm.functions), fm.warnings)
  end
  local (iterators::String, warnings) = flat("IteratorScope.M")
  #= g(4): each of the two rounds adds 2 + 3 (the inner loop) and 4 (the variable after it) =#
  @test occursin("p = 18.0", iterators) && isempty(warnings)
  #= half = v[3] / 2 = 2; atHalf = 10 + (2 - 1) * (20 - 10) / (2 - 1) = 20; b = atHalf + v[1] = 21 =#
  @test occursin("Peak'(2.0, 21.0)", flat("FunctionParameter.M")[1])
  local ragged::String = flat("RaggedLayers.M")[1]
  @test occursin("'lay[2].T[3]'", ragged) && occursin("start = 3.0", ragged) && !occursin("'lay[1].T[3]'", ragged)
  local removed::String = flat("RemovedByCondition.M")[1]
  @test occursin("'c[1].v'", removed) && !occursin("sub", removed)
  local nested::String = flat("NestedSizes.M")[1]
  @test occursin("'con[2].lay[1].T[3]'", nested) && occursin("'con[2].lay[2].T[2]'", nested) &&
        occursin("'con[2].T[5]'", nested) && !occursin("'con[1].lay[1].T[3]'", nested) &&
        !occursin("'con[1].lay[2]", nested) && !occursin("'con[1].T[3]'", nested)
  #= The subscript `sum(layers.nSta[k] for k in 1:i - 1) + j` evaluated (SimplifyExp.simplifyReduction). =#
  @test occursin("'con[2].T[4]' = 'con[2].lay[2].T[1]'", nested)
  local constrained::String = flat("ConstrainingFinal.M")[1]
  @test occursin("par = 'LibraryPatterns.ConstrainingFinal.Special'(k, 3.0)", constrained)
  local movers::String = flat("ElementRecords.M")[1]
  @test occursin("'pum[2].eff.per'.peak = 'LibraryPatterns.ElementRecords.Peak'(2.0, 1.0)", movers) &&
        occursin("'pum[2].eff.V_max' = 4.0", movers) && occursin("'pum[1].eff.V_max' = 2.0", movers)
  @test occursin("'bui[2].Q[3,2]'", flat("DeducedSize.M")[1])
  local buses::String = flat("BusArrays.M")[1]
  @test occursin("'src[2].y' = 'bus[2].a'", buses) && occursin("'bus[1].a' = 'b1.a'", buses) &&
        occursin("'bus[1].a' = 'snk.u'", buses)
  local element::String = flat("BusArrays.ElementOfVector")[1]
  @test occursin("'bus.m' = 'a.bus.m'", element) && !occursin("'bus.m[1]'", element)
  local records::String = flat("RecordArray.M")[1]
  @test occursin("'air.dat[2]' = 'LibraryPatterns.RecordArray.Construction'(20.0)", records) &&
        occursin("'air.dat[3]'.lay = 'LibraryPatterns.RecordArray.Layer'(3.0)", records)
end
