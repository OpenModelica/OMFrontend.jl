package RaggedComponents "arrays of components whose dimensions differ per element (Buildings' MultiLayer: SingleLayer lay[nLay])"
  model Layer "a layer's number of states from its parameters (Buildings.HeatTransfer.Conduction.SingleLayer)"
    parameter Boolean stateAtSurface_a = true;
    parameter Boolean stateAtSurface_b = true;
    final parameter Integer nSta = if stateAtSurface_a or stateAtSurface_b then 2 else 1;
    Real T[nSta](each start = 1, each fixed = true);
  equation
    der(T) = -T;
  end Layer;

  model ConditionPerElement "the if-condition of nSta differs per element: 2, 1, 2 states (omc 1.27.1's flat model)"
    parameter Integer nLay = 3;
    Layer lay[nLay](stateAtSurface_a = {true, false, false}, stateAtSurface_b = {false, false, true});
  end ConditionPerElement;

  model ConditionAllEqual "the same condition in every element: the branch selected, 2 states each"
    Layer lay[2](each stateAtSurface_a = true, each stateAtSurface_b = false);
  end ConditionAllEqual;

  record Mat "a layer's material (Buildings.HeatTransfer.Data.BaseClasses.Material)"
    parameter Real x = 1;
    parameter Integer nSta = 1;
    parameter Boolean steadyState = x < 0 annotation(Evaluate = true);
  end Mat;
  record Concrete = Mat(x = 2, nSta = 3);
  record Board = Mat(x = 3, nSta = 1);
  record Construction "Buildings.HeatTransfer.Data.OpaqueConstructions.Generic"
    parameter Integer nLay = size(material, 1);
    parameter Mat material[:];
    parameter Integer nSta[nLay] = {material[i].nSta for i in 1:nLay};
  end Construction;

  model MatLayer "a layer's states from its material record (Buildings.HeatTransfer.Conduction.SingleLayer)"
    parameter Mat material;
    parameter Integer nSta2 = material.nSta annotation(Evaluate = true);
    parameter Boolean stateAtSurface_a = true;
    final parameter Integer nSta = max(nSta2, 2);
    parameter Real m[nSta] = fill(material.x / nSta, nSta);
    Real T[nSta](start = if stateAtSurface_a then fill(2.0, nSta) else fill(1.0, nSta));
    Real y;
  equation
    if not material.steadyState then
      for i in 1:nSta loop
        der(T[i]) = -material.x * T[i];
      end for;
    else
      for i in 1:nSta loop
        T[i] = 0;
      end for;
    end if;
    if nSta - 2 > 0 then
      y = T[1] + 1;
    else
      y = T[1];
    end if;
  end MatLayer;

  model Multi "Buildings.HeatTransfer.Conduction.MultiLayer"
    parameter Construction layers;
    MatLayer lay[layers.nLay](final nSta2 = {layers.nSta[i] for i in 1:layers.nLay},
                              material = {layers.material[i] for i in 1:size(layers.material, 1)});
  end Multi;

  model RaggedInVectorized "a ragged array of components inside an array of components (Buildings' conExtWin[3] with opa.lay[nLay])"
    parameter Construction con[1] = {Construction(material = {Concrete(), Board(), Concrete()})};
    Multi wal[1](layers = con);
  end RaggedInVectorized;
end RaggedComponents;
