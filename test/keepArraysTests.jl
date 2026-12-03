#= Arrays kept (scalarize = false): the flat model keeps array variables, for-equations and
   array equations; Frontend.scalarizeKeptArrays turns it into the model a scalarizing
   flatten gives (same variables, same equations up to their order). =#
const KEEP_ARRAYS_FILE = "./KeepArrays/KeepArrays.mo"

const _FLOW_SUM = r"^\(?-?[\w.\[\]$]+\)?(?:[-+][\w.\[\]$]+)+=0\.0$"

"""
  An equation (its text without spaces) with the terms of a connection's flow sum sorted, and the
  sides of any other equation. The connection sets keep their connectors in insertion order, and the
  two flattens add the flows of an array connector in a different order, so a sum's terms may come
  in a different order; a potential equation rerolled into a for-equation has one orientation for
  all its elements, the scalar ones that of each set.
"""
function _canonicalEquation(eq::String)::String
  if !occursin(_FLOW_SUM, eq)
    local sides::Vector{SubString{String}} = split(eq, "=")
    return length(sides) == 2 ? join(sort(sides), "=") : eq
  end
  local terms::Vector{String} = [m.match for m in eachmatch(r"\(?[-+]?[\w.\[\]$]+\)?", replace(eq, "=0.0" => ""))]
  local signed::Vector{String} = [(startswith(t, "(-") || startswith(t, "-") ? "-" : "+") * strip(t, ['(', ')', '-', '+']) for t in terms]
  return join(sort(signed)) * "=0.0"
end

function _flatEquationSet(fm)
  local F = OMFrontend.Frontend
  return sort([_canonicalEquation(replace(F.toString(eq), " " => "")) for eq in fm.equations])
end

_flatVariableSet(fm) = sort([OMFrontend.Frontend.toString(v.name) for v in fm.variables])

function _keepAndScalarized(model)
  local scode = OMFrontend.translateToSCode(OMFrontend.parseFile(KEEP_ARRAYS_FILE))
  local (kept, _) = OMFrontend.instantiateSCodeToFM(model, scode; scalarize = false)
  local (scal, _) = OMFrontend.instantiateSCodeToFM(model, scode; scalarize = true)
  return (kept, scal)
end

@testset "Arrays kept, then scalarized" begin
  for m in ("ArrayDecay", "ArrayDecayVec", "Chain", "ComponentArrayConnects", "RecordArray", "WholeArrayArgument")
    @testset "$m" begin
      local (kept, scal) = _keepAndScalarized("KeepArrays." * m)
      #= Arrays are kept: fewer variables than the scalarized model. =#
      @test length(kept.variables) < length(scal.variables)
      local conv = OMFrontend.Frontend.scalarizeKeptArrays(kept)
      @test _flatVariableSet(conv) == _flatVariableSet(scal)
      @test _flatEquationSet(conv) == _flatEquationSet(scal)
    end
  end
end

@testset "Connects of a component array are resolved" begin
  local scode = OMFrontend.translateToSCode(OMFrontend.parseFile(KEEP_ARRAYS_FILE))
  local text = OMFrontend.toFlatModelica(OMFrontend.instantiateSCodeToFM("KeepArrays.ComponentArrayConnects", scode; scalarize = false))
  @test !occursin("connect(", text)
  #= the connects of the component array's elements, one for-equation (rerolled connection equations) =#
  @test occursin("'t.g1.y'['\$i1'] = 't.g2.u'['\$i1']", text) ||
        occursin("'t.g2.u'['\$i1'] = 't.g1.y'['\$i1']", text)
end

@testset "A parameter field of a component array read in its class: the reference kept" begin
  #= dp_nominal_pos evaluated in the elements' shared class is the field over all of them ({2.0, 3.0, 1.0}), an
     operand of another type than the Real the equation was typed for: kept as the reference (NFEvalConstants;
     Buildings' PressureDrop[nRes] resSeries) =#
  local program = OMFrontend.OpenModelicaParser.parseString("""
    package FieldThroughBinding
      model NominalResistance
        parameter Real dp_nominal;
        final parameter Real dp_nominal_pos = abs(dp_nominal);
        final parameter Boolean computeFlowResistance = dp_nominal_pos > 1e-10 annotation(Evaluate = true);
        Real dp = dp_nominal_pos * time;
        Real y;
      equation
        if computeFlowResistance then
          y = dp / sqrt(dp_nominal_pos);
        else
          y = 0;
        end if;
      end NominalResistance;
      model M
        parameter Integer n = 3;
        parameter Real dp_nominal = 1;
        NominalResistance res[n](dp_nominal = {dp_nominal * (1 + mod(i, 3)) for i in 1:n});
      end M;
    end FieldThroughBinding;
    """)
  local (fm, _) = OMFrontend.instantiateSCodeToFM("FieldThroughBinding.M", OMFrontend.translateToSCode(program); scalarize = false)
  local flat = OMFrontend.toString(fm)
  @test occursin("res[\$i1].y = res[\$i1].dp / sqrt(res[\$i1].dp_nominal_pos)", flat)
  @test !occursin("sqrt({", flat)
end

@testset "A constant of a package local to a component array: one value, not an array" begin
  #= `x = P.c` in `C c[3]` with `replaceable package P`: a for-equation, not the array equality `c.x = 2.0` of a
     Real[3] and a Real (Buildings' PartialResistance `port_a.h_outflow = Medium.h_default`, isVectorizedWhole) =#
  local program = OMFrontend.OpenModelicaParser.parseString("""
    package LocalPackageConstant
      package Pk
        constant Real c = 2;
      end Pk;
      model C
        replaceable package P = Pk;
        Real x;
      equation
        x = P.c;
      end C;
      model M
        C c[3];
      end M;
    end LocalPackageConstant;
    """)
  local (fm, _) = OMFrontend.instantiateSCodeToFM("LocalPackageConstant.M", OMFrontend.translateToSCode(program); scalarize = false)
  @test occursin("c[\$i1].x = 2.0", OMFrontend.toString(fm))
end

@testset "A field bound by an each modifier read in its class: the reference kept" begin
  #= `y = k` in `C c[2](each final k = b)`, b evaluated: k's value is the binding's one value, the reference the
     field over both elements; `c.y = true` was an array equal to a scalar (NFEvalConstants; Buildings'
     PlaceholderLogical `phHeaCoo[nEqu](each final u_internal = have_heaWat)`, MinimumFlow ControllerDualMode) =#
  local program = OMFrontend.OpenModelicaParser.parseString("""
    package EachFieldReference
      model C
        parameter Boolean k;
        Boolean y;
      equation
        y = k;
      end C;
      model M
        parameter Boolean b = true annotation(Evaluate = true);
        C c[2](each final k = b);
      end M;
    end EachFieldReference;
    """)
  local (fm, _) = OMFrontend.instantiateSCodeToFM("EachFieldReference.M", OMFrontend.translateToSCode(program); scalarize = false)
  local flat = OMFrontend.toString(fm)
  @test occursin("c.y = c.k", flat)
  @test !occursin("c.y = true", flat)
end

@testset "A record field read per element of an enclosing array: its own element's value" begin
  #= `lay(material = {layers.material[i] for i in ...})` in `Wall w[2](layers = dat)`: `w.layers.material[i]`'s value
     is over w first; i applied to w's dimension gave w[i]'s layers ({{...}}[3], out of range) and w[$i2]'s own one
     was lost (Buildings' MultiLayer in an array of constructions, `if material.steadyState`) =#
  local program = OMFrontend.OpenModelicaParser.parseString("""
    package FieldOverEnclosing
      record Mat
        parameter Real c = 1;
        parameter Boolean steady = c < 1e-10;
      end Mat;
      record Layers
        parameter Integer n = 3;
        parameter Mat material[n];
      end Layers;
      model Layer
        parameter Mat material;
        Real u(start = 1, fixed = true);
      equation
        if material.steady then
          u = 1;
        else
          der(u) = -u;
        end if;
      end Layer;
      model Wall
        parameter Layers layers;
        Layer lay[layers.n](material = {layers.material[i] for i in 1:size(layers.material, 1)});
      end Wall;
      model M
        parameter Layers dat[2] = {Layers(n = 3, material = {Mat(c = 0), Mat(c = 1), Mat(c = 2)}),
                                   Layers(n = 3, material = {Mat(c = 1), Mat(c = 0), Mat(c = 2)})};
        Wall w[2](layers = dat);
      end M;
    end FieldOverEnclosing;
    """)
  local scode = OMFrontend.translateToSCode(program)
  local (kept, _) = OMFrontend.instantiateSCodeToFM("FieldOverEnclosing.M", scode; scalarize = false)
  local (scal, _) = OMFrontend.instantiateSCodeToFM("FieldOverEnclosing.M", scode; scalarize = true)
  #= steady: w[1].lay[1] and w[2].lay[2] =#
  local expected::Vector{String} = sort([(i, j) in ((1, 1), (2, 2)) ? "1.0=w[$(i)].lay[$(j)].u" :
                                         "-w[$(i)].lay[$(j)].u=der(w[$(i)].lay[$(j)].u)" for i in 1:2 for j in 1:3])
  @test _flatEquationSet(scal) == expected
  @test _flatEquationSet(OMFrontend.Frontend.scalarizeKeptArrays(kept)) == expected
end

@testset "A ragged array of components with connects inside: element by element, the connects kept" begin
  #= `ConR conExt[2](nLay = {1, 2})`, each with a chain of nLay conductors: the loop of connects `for i in 1:nLay - 1`
     over a range per element ("got invalid range 1:{0, 1}" where the class was flattened once), and the connects of
     the element-wise flatten dropped by scalarizeEquations (flows defaulted to zero; Buildings' Case600FF conExt) =#
  local program = OMFrontend.OpenModelicaParser.parseString("""
    package RaggedConnects
      connector HP
        Real T;
        flow Real Q_flow;
      end HP;
      model Cond
        parameter Real G = 1;
        HP port_a, port_b;
      equation
        port_a.Q_flow = G * (port_a.T - port_b.T);
        port_a.Q_flow + port_b.Q_flow = 0;
      end Cond;
      model Src
        parameter Real T0;
        HP port;
      equation
        port.T = T0;
      end Src;
      model Multi
        parameter Integer nLay;
        HP port_a, port_b;
        Cond lay[nLay];
      equation
        connect(port_a, lay[1].port_a);
        for i in 1:nLay - 1 loop
          connect(lay[i].port_b, lay[i + 1].port_a);
        end for;
        connect(lay[nLay].port_b, port_b);
      end Multi;
      model ConR
        parameter Integer nLay;
        HP opa_a, opa_b;
        Multi opa(nLay = nLay);
      equation
        connect(opa.port_a, opa_a);
        connect(opa.port_b, opa_b);
      end ConR;
      model M
        ConR conExt[2](nLay = {1, 2});
        Src hot[2](each T0 = 300), cold[2](each T0 = 290);
      equation
        connect(conExt.opa_a, hot.port);
        connect(conExt.opa_b, cold.port);
      end M;
    end RaggedConnects;
    """)
  local scode = OMFrontend.translateToSCode(program)
  local (kept, _) = OMFrontend.instantiateSCodeToFM("RaggedConnects.M", scode; scalarize = false)
  local (scal, _) = OMFrontend.instantiateSCodeToFM("RaggedConnects.M", scode; scalarize = true)
  local k = _flatEquationSet(OMFrontend.Frontend.scalarizeKeptArrays(kept))
  @test k == _flatEquationSet(scal)
  #= the chain of conExt[2]: its two conductors joined, not each one's flow defaulted to zero =#
  @test "conExt[2].opa.lay[1].port_b.T=conExt[2].opa.lay[2].port_a.T" in k
  @test !("conExt[2].opa.lay[1].port_b.Q_flow=0.0" in k)
end

@testset "A parameter whose binding evaluates in part: the reference kept" begin
  #= In `pum[2](final per = per)`, `vNom = per.pressure.V[n]` read in the loop over pum: the field's value comes from
     the record modifier `pressure = if per.have then ...`, whose condition per element is not evaluated there. The
     value was `pum.eff.per.pressure.V[pum.eff.n]`, an element of no pump (NFEvalConstants; Buildings'
     FlowMachineInterface V_flow_nominal, PumpParallel) =#
  local program = OMFrontend.OpenModelicaParser.parseString("""
    package PartialBinding
      record P
        parameter Real V[3];
      end P;
      record D
        parameter P pressure;
        parameter Boolean have = true;
      end D;
      model E
        parameter D per;
        parameter Integer n annotation(Evaluate = true);
        parameter Real w[size(per.pressure.V, 1)] = fill(1.0, 3);
        final parameter Real vNom = per.pressure.V[n];
        Real x;
      equation
        x = time * vNom;
      end E;
      model Mover
        parameter D per;
        E eff(per(final pressure = if per.have then per.pressure else P(V = zeros(3))), final n = 3);
      end Mover;
      model M
        parameter D per[2](each pressure(V = {1, 2, 3}));
        Mover pum[2](final per = per);
      end M;
    end PartialBinding;
    """)
  local (fm, _) = OMFrontend.instantiateSCodeToFM("PartialBinding.M", OMFrontend.translateToSCode(program); scalarize = false)
  local flat = OMFrontend.toString(fm)
  @test occursin("pum[\$i1].eff.x = time * pum[\$i1].eff.vNom", flat)
  @test !occursin("pum.eff.per.pressure.V[", flat)
end

@testset "An if-expression over a component array evaluated in its class: each element's branch" begin
  #= `vMax = if per.vMax > 1e-10 then per.vMax else vNom` in `p[2]`, read by an if-equation's condition: the condition
     is evaluated over the components, each element took the branch whole, {{1.0, 3.0}, {1.0, 3.0}} (Buildings'
     FlowMachineInterface V_flow_max in SeriesConstantFlow's bui[3]) =#
  local program = OMFrontend.OpenModelicaParser.parseString("""
    package IfOverComponents
      record Data
        parameter Real V[:] = {0, 0} annotation(Evaluate = true);
        final parameter Real vMax = V[end] - V[end - 1];
      end Data;
      model Eff
        parameter Data per;
        final parameter Real vNom = per.V[end];
        final parameter Real vMax = if per.vMax > 1e-10 then per.vMax else vNom;
        Real y;
      equation
        if vMax > 2 then
          y = 1;
        else
          y = 2;
        end if;
      end Eff;
      model Pump
        parameter Data per;
        Eff eff(final per = per);
      end Pump;
      model M
        Pump p[2](per(V = {{1, 2, 3}, {4, 5, 8}}));
      end M;
    end IfOverComponents;
    """)
  local (fm, _) = OMFrontend.instantiateSCodeToFM("IfOverComponents.M", OMFrontend.translateToSCode(program); scalarize = false)
  local vMax = only(v for v in fm.variables if OMFrontend.Frontend.toString(v.name) == "p.eff.vMax")
  @test OMFrontend.Frontend.toString(vMax.binding) == "{1.0, 3.0}"
end
