#= /*
* This file is part of OpenModelica.
*
* Copyright (c) 1998-2026, Open Source Modelica Consortium (OSMC),
* c/o Linköpings universitet, Department of Computer and Information Science,
* SE-58183 Linköping, Sweden.
*
* All rights reserved.
*
* THIS PROGRAM IS PROVIDED UNDER THE TERMS OF AGPL VERSION 3 LICENSE OR
* THIS OSMC PUBLIC LICENSE (OSMC-PL) VERSION 1.8.
* ANY USE, REPRODUCTION OR DISTRIBUTION OF THIS PROGRAM CONSTITUTES
* RECIPIENT'S ACCEPTANCE OF THE OSMC PUBLIC LICENSE OR THE GNU AGPL
* VERSION 3, ACCORDING TO RECIPIENTS CHOICE.
*
* The OpenModelica software and the OSMC (Open Source Modelica Consortium)
* Public License (OSMC-PL) are obtained from OSMC, either from the above
* address, from the URLs:
* http://www.openmodelica.org or
* https://github.com/OpenModelica/ or
* http://www.ida.liu.se/projects/OpenModelica,
* and in the OpenModelica distribution.
*
* GNU AGPL version 3 is obtained from:
* https://www.gnu.org/licenses/licenses.html#GPL
*
* This program is distributed WITHOUT ANY WARRANTY; without
* even the implied warranty of MERCHANTABILITY or FITNESS
* FOR A PARTICULAR PURPOSE, EXCEPT AS EXPRESSLY SET FORTH
* IN THE BY RECIPIENT SELECTED SUBSIDIARY LICENSE CONDITIONS OF OSMC-PL.
*
* See the full OSMC Public License conditions for more details.
*
*/ =#

#= The `inverse` annotations of functions (omc NFFunctionInverse). FUNCTION_INV is defined in
   FrontendInterfaces/Interfaces.jl, before MODELICA_FUNCTION. =#

"""
    instInverses(fnNode, fn) -> Vector{FUNCTION_INV}

The `inverse` annotations of the function `fn` of `fnNode`, their calls instantiated in the function's scope (typed
with its body, `typeInverse`); `NO_FUNCTION_INVERSES` for a function without one. An error for a function that has
one and not exactly one output, and for an inverse of a name that is not an input (omc instInverses).
"""
function instInverses(fnNode::InstNode, fn::MODELICA_FUNCTION)::Vector{FUNCTION_INV}
  local invMods::List{SCode.Mod} = getInverseAnnotations(definition(fnNode))
  listEmpty(invMods) && return NO_FUNCTION_INVERSES
  local info::SourceInfo = InstNode_info(fnNode)
  if listLength(fn.outputs) != 1
    Error.addSourceMessage(Error.FUNCTION_INVALID_OUTPUTS_FOR_INVERSE, list(AbsynUtil.pathString(name(fn))), info)
    fail()
  end
  local inverses = FUNCTION_INV[]
  for m in invMods
    m isa SCode.MOD || continue
    for s in m.subModLst
      instInverseSubMod!(inverses, s, fnNode, fn, info)
    end
  end
  return inverses
end

"`inverse(u = g(...))`: the inverse for the input `u` of `fn` added to `inverses`; other modifiers are not inverses."
function instInverseSubMod!(inverses::Vector{FUNCTION_INV}, submod::SCode.NAMEMOD, fnNode::InstNode, fn::MODELICA_FUNCTION,
                            info::SourceInfo)::Nothing
  local mod::SCode.Mod = submod.mod
  (mod isa SCode.MOD && listEmpty(mod.subModLst) && isSome(mod.binding)) || return nothing
  local callExp::Absyn.Exp = Util.getOption(mod.binding)
  callExp isa Absyn.CALL || return nothing
  local index::Int = 0
  for (i, input) in enumerate(fn.inputs)
    name(input) == submod.ident && (index = i; break)
  end
  if index == 0
    Error.addSourceMessage(Error.INVALID_FUNCTION_DERIVATIVE_INPUT, list(submod.ident, AbsynUtil.pathString(name(fn))), info)
    fail()
  end
  push!(inverses, FUNCTION_INV(index, submod.ident, instExp(callExp, fnNode, info)))
  return nothing
end

"The inverse `fnInv` of `fn` with its call typed (omc typeInverse)."
function typeInverse(fnInv::FUNCTION_INV, fn::MODELICA_FUNCTION)::FUNCTION_INV
  local (call::Expression, _, _) = typeExp(fnInv.inverseCall, ORIGIN_FUNCTION, InstNode_info(fn.node))
  return FUNCTION_INV(fnInv.inputIndex, fnInv.inputName, call)
end

"The modifiers of the `inverse` annotations of a function's definition."
function getInverseAnnotations(definition::SCode.Element)::List{SCode.Mod}
  local ann::SCode.ANNOTATION
  @match definition begin
    SCode.CLASS(cmt = SCode.COMMENT(annotation_ = SOME(ann))) => SCodeUtil.lookupNamedAnnotations(ann, "inverse")
    _ => nil
  end
end
