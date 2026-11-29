#=
A function's protected parameter bound to its inputs has no value before the call (Typing.typeIfExpression).

`n = size(r.v, 1)` used as a subscript is structural, and with it the input's field `r.v`; an if-expression over
`r.v` in a later binding was then evaluated to select its branch: "Constant r.v is used without having been given a
value" (Buildings 13.0.0, Fluid.Movers.BaseClasses.Euler.getPeak: 128 of its examples). In a function only a constant
condition selects a branch when the expression is typed.
=#

const FUNCTION_PARAMETER_MODEL = """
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
"""

@testset "a function's protected parameters bound to its inputs" begin
  local fm = OMFrontend.instantiate("FunctionParameter.M"; string = FUNCTION_PARAMETER_MODEL)
  local flat::String = OMFrontend.toFlatModelica(fm.model, fm.functions)
  #= half = v[3] / 2 = 2; atHalf = 10 + (2 - 1) * (20 - 10) / (2 - 1) = 20; b = atHalf + v[1] = 21 =#
  @test occursin("p = 'FunctionParameter.Peak'(2.0, 21.0)", flat)
end
