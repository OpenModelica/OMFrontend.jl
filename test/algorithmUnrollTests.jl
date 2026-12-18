#=
Tests for the algorithm-level for-loop unroller in Flatten.jl.

The unroller fires when:
  - the `ALG_FOR` has a present range that evaluates to a literal integer
    range,
  - the iteration count is at most `ALG_UNROLL_MAX_ITERATIONS` (currently
    16),
  - the body does not contain `break` or `return` at any depth.

A `when` inside `for` inside a normal algorithm section remains forbidden
by the Modelica spec; the first testset locks that rejection in place.
=#

function _flattenFM_algunroll(model::String, file::String)
  sp = OMFrontend.parseFile(file)
  scode = OMFrontend.translateToSCode(sp)
  return OMFrontend.instantiateSCodeToFM(model, scode)
end

@testset "Algorithm: when-in-for-in-algorithm is rejected" begin
  rejected = false
  redirect_stdio(stdout=devnull, stderr=devnull) do
    try
      _flattenFM_algunroll("AlgorithmForOfWhen",
                          "./Models/AlgorithmForWhenUnroll.mo")
    catch e
      rejected = true
    end
  end
  @test rejected
end

@testset "Algorithm: for-of-if with iter as subscript is unrolled" begin
  (fm, _) = _flattenFM_algunroll("AlgorithmForOfIfSubscript",
                                "./Models/AlgorithmForWhenUnroll.mo")
  s = OMFrontend.toString(fm)
  @test occursin("if time >= t[1]", s)
  @test occursin("if time >= t[2]", s)
  @test occursin("if time >= t[3]", s)
  @test !occursin(r"for\s+i\s+in", s)
  #= an algorithm section printed on its own (its statements a Vector) =#
  local algs = join((OMFrontend.Frontend.toString(a) for a in fm.algorithms), "\n")
  @test occursin("if time >= t[1]", algs)
end

@testset "Algorithm: for-loop with iter as a value is also unrolled" begin
  (fm, _) = _flattenFM_algunroll("AlgorithmForOfIfValue",
                                "./Models/AlgorithmForWhenUnroll.mo")
  s = OMFrontend.toString(fm)
  @test occursin("coef[1]", s)
  @test occursin("2.0 * coef[2]", s)
  @test occursin("3.0 * coef[3]", s)
  @test !occursin(r"for\s+i\s+in", s)
end

@testset "Algorithm: for-loop above N=16 cap stays as for-loop" begin
  (fm, _) = _flattenFM_algunroll("AlgorithmForOfIfBigRange",
                                "./Models/AlgorithmForWhenUnroll.mo")
  s = OMFrontend.toString(fm)
  @test occursin(r"for\s+i\s+in\s+1:200", s)
end

@testset "Algorithm: each pass of an unrolled loop its own body, at no cost per class of the program" begin
  #= A for loop whose body has an if and an inner for loop, beside 200 other models. The body was deep-copied once
     per pass, and the copy followed the statements' references into the whole program: 5.5 GB of allocations here
     (54 GB beside 1000 models); 0.4 MB without the copy. =#
  local io = IOBuffer()
  println(io, "package UnrollCost")
  for k in 1:200
    println(io, "  model M$k\n    parameter Real p[3] = {1, 2, 3};\n    Real x[3](each start = 0, each fixed = true);\n",
            "  equation\n    der(x) = p;\n  end M$k;")
  end
  println(io, """
    model F
      Real x(start = 0, fixed = true);
      Integer n[2];
      Real m[2, 2];
    equation
      der(x) = 1;
    algorithm
      for i in 1:2 loop
        if x > 0.3 * i then
          n[i] := i;
        else
          n[i] := 0;
        end if;
        for j in 1:2 loop
          m[i, j] := x * i + j;
        end for;
      end for;
    end F;
  end UnrollCost;""")
  mktempdir() do dir
    local file = joinpath(dir, "UnrollCost.mo")
    write(file, String(take!(io)))
    local scode = OMFrontend.translateToSCode(OMFrontend.parseFile(file))
    local flat = () -> OMFrontend.instantiateSCodeToFM("UnrollCost.F", scode)
    local s = OMFrontend.toString(first(flat()))
    @test occursin(r"if x > 0\.3 then\s+n\[1\] := 1;", s)
    @test occursin(r"if x > 0\.6 then\s+n\[2\] := 2;", s)
    #= the inner loop is kept, once per pass of the outer one =#
    @test occursin(r"for j in 1:2 loop\s+m\[1, j\] := x \+ j;", s)
    @test occursin(r"for j in 1:2 loop\s+m\[2, j\] := x \* 2\.0 \+ j;", s)
    @test !occursin(r"for\s+i\s+in", s)
    @test (@allocated flat()) < 50 * 2^20
  end
end
