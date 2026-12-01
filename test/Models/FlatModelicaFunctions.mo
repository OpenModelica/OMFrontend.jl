package FlatModelicaFunctions
  "Models of test/flatModelicaFunctionTests.jl: the flat Modelica of models with functions"

  function extSin "an external function: no body"
    input Real x;
    output Real y;
  external "C" y = ext_sin(x);
  end extSin;

  function twice "the only function of OneFunction"
    input Real x;
    output Real y;
  algorithm
    y := 2 * x;
  end twice;

  function cube "one statement, an inverse annotation: its calls are not inlined"
    input Real u;
    input Real k;
    output Real y;
  algorithm
    y := k * u ^ 3;
    annotation(inverse(u = cubeRoot(y = y, k = k)));
  end cube;

  function cubeRoot "the inverse of cube for u"
    input Real y;
    input Real k;
    output Real u;
  algorithm
    u := sign(y) * abs(y / k) ^ (1 / 3);
  end cubeRoot;

  model InverseFunction "y = cube(x, 2) with y known: a backend solves it for x by cubeRoot"
    Real x(start = 1);
    Real y = time + 1;
  equation
    y = cube(x, 2);
  end InverseFunction;

  model ExternalFunction "a call of an external function"
    Real y = extSin(time);
  end ExternalFunction;

  model OneFunction "one function: its function tree is a leaf"
    Real y = twice(time);
  end OneFunction;

  model NoFunction "no function: its function tree is empty"
    Real y = time;
  end NoFunction;
end FlatModelicaFunctions;
