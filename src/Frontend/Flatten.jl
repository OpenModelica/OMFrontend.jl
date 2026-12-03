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

module FunctionTreeImpl
  using MetaModelica
  import OpenModelicaParser.Absyn: SourceInfo, SOURCEINFO, sourceInfo
  using ExportAll
  import ..Absyn
  import ..Frontend.MODELICA_FUNCTION
  import ..Frontend.toString
  import ..Frontend.toFlatString
  import ..Frontend.AbsynUtil
  const Key = Absyn.Path
  const Value = MODELICA_FUNCTION
  include("../Util/baseAvlTreeCode.jl")
  const addConflictDefault = addConflictKeep
  keyStr(k::Key)::String = AbsynUtil.pathString(k)
  valueStr(v::Value)::String = toFlatString(v)
  #= The order of the path strings (John 2023-04-03: Julia's default comparison of the paths gave another order). =#
  keyCompare(inKey1::Key, inKey2::Key)::Int = stringCompare(keyStr(inKey1), keyStr(inKey2))
end #= FunctionTreeImpl =#
"""The functions of a flat model by name."""
const FunctionTree = FunctionTreeImpl.Tree

import .FunctionTree

function flatten(classInst::InstNode, name::String; prefix = COMPONENT_REF_EMPTY(), isTopLevel::Bool = true)
  local flatModel::FLAT_MODEL
  local sections::Sections
  local vars::Vector{VARIABLE}
  local eql::Vector{Equation}
  local ieql::Vector{Equation}
  local alg::Vector{ALGORITHM}
  local ialg::Vector{ALGORITHM}
  local structuralSubmodels::List{FLAT_MODEL} = nil
  local cmt::Option{SCode.COMMENT}
  sections = SECTIONS_EMPTY()
  #@debug "CALLING TOP LEVEL FLATTEN"
  cmt = SCodeUtil.getElementComment(definition(classInst))
  isTopLevel && empty!(_deletedElementCrefs())
  isTopLevel && (_elementwiseNeeded()[] = false)
  (vars, sections, structuralSubmodels) = flattenClass(
    getClass(classInst),
    prefix,
    Visibility.PUBLIC,
    NONE(),
    VARIABLE[],
    sections,
    structuralSubmodels,
    isTopLevel = isTopLevel,
  )
  isTopLevel && Error.assertion(!_elementwiseNeeded()[],
                                getInstanceName() + " left an array of components to flatten element by element: " + name,
                                sourceInfo())
  flatModel = begin
    @match sections begin
      SECTIONS(__) => begin
        eql = sections.equations
        ieql = sections.initialEquations
        alg = sections.algorithms #Was reverse
        ialg = sections.initialAlgorithms #Was reverse
        FLAT_MODEL(name,
                   vars,
                   eql,
                   ieql,
                   alg,
                   ialg,
                   structuralSubmodels,
                   NONE(),
                   cmt)
      end
      _ => begin
        FLAT_MODEL(name,
                   vars,
                   Equation[],
                   Equation[],
                   ALGORITHM[],
                   ALGORITHM[],
                   nil,
                   NONE(),
                   cmt)
      end
    end
  end
  return flatModel
end

function collectFunctions(flatModel::FLAT_MODEL, ::String)::FunctionTree
  return collectModelFuncs(flatModel, FunctionTreeImpl.new())
end

"""
    collectModelFuncs(flatModel::FLAT_MODEL, funcs::FunctionTree) -> FunctionTree

The functions `flatModel` calls, with those of its structural modes (`structuralSubmodels`):
a mode is a flat model of its own, and the backend generates its code with the model's
functions (a table in a mode was an undefined function).
"""
function collectModelFuncs(flatModel::FLAT_MODEL, funcs::FunctionTree)::FunctionTree
  funcs = ArrayUtil.fold(flatModel.variables, collectComponentFuncs, funcs, FunctionTree)
  funcs = ArrayUtil.fold(flatModel.equations, collectEquationFuncs, funcs, FunctionTree)
  funcs = ArrayUtil.fold(flatModel.initialEquations, collectEquationFuncs, funcs, FunctionTree)
  funcs = ArrayUtil.fold(flatModel.algorithms, collectAlgorithmFuncs, funcs, FunctionTree)
  funcs = ArrayUtil.fold(flatModel.initialAlgorithms, collectAlgorithmFuncs, funcs, FunctionTree)
  for mode in flatModel.structuralSubmodels
    funcs = collectModelFuncs(mode, funcs)
  end
  return funcs
end

function flattenClass(
  cls::Class,
  prefix::ComponentRef,
  visibility::VisibilityType,
  binding::Option{<:Binding},
  vars::Vector{VARIABLE},
  sections::Sections,
  #= Extension. Models that are a structural part of a flat model and should not be merged.=#
  structuralSubModels::List{FLAT_MODEL},
  #= End extension =#
  ;
  isTopLevel::Bool = false,
  )
  #@info "CALLING flattenClass"
  local comps::Vector{InstNode}
  local bindings::List{Binding}
  local b::Binding
  @match cls begin
    #= A type (`type T extends Integer`) has no variables of its own (omc flattenClass). =#
    INSTANCED_CLASS(restriction = RESTRICTION_TYPE(__)) => ()

    INSTANCED_CLASS(elements = CLASS_TREE_FLAT_TREE(components = comps)) =>
      begin
        local elementwiseNeeded = _elementwiseNeeded()
        if isSome(binding)
          @match SOME(b) = binding
          if isBound(b)
            b = flattenBinding(b, rest(prefix))
            bindings = getRecordBindings(b, comps)
            Error.assertion(
              listLength(bindings) == arrayLength(comps),
              getInstanceName() +
              " got record binding with wrong number of elements for " +
              toString(prefix),
              sourceInfo(),
            )
            for c in comps
              (vars, sections) = flattenComponent(
                c,
                prefix,
                visibility,
                SOME(listHead(bindings)),
                vars,
                sections,
                structuralSubModels,
                isTopLevel = isTopLevel,
              )
              elementwiseNeeded[] && break
              bindings = listRest(bindings)
            end
          else
            for c in comps
              (vars, sections, structuralSubModels) =
                flattenComponent(c, prefix, visibility, binding,
                                 vars, sections, structuralSubModels,
                                 isTopLevel = isTopLevel)
              elementwiseNeeded[] && break
            end
          end
        else
          for c in comps
            (vars, sections, structuralSubModels) =
              flattenComponent(c, prefix, visibility, NONE(),
                               vars, sections, structuralSubModels,
                               isTopLevel = isTopLevel)
            elementwiseNeeded[] && break
          end
        end
        elementwiseNeeded[] || (sections = flattenSections(cls.sections, prefix, sections))
        ()
      end

    TYPED_DERIVED(__) => begin
       (vars, sections) = flattenClass(
        getClass(cls.baseClass),
        prefix,
        visibility,
        binding,
        vars,
        sections,
        structuralSubModels,
        isTopLevel = isTopLevel,
      )
      ()
    end

    INSTANCED_BUILTIN(__) => ()

    _ => begin
      Error.assertion(
        false,
        getInstanceName() +
        " got non-instantiated component " +
        toString(prefix) +
        "\\n",
        sourceInfo(),
      )
      ()
    end
  end
  return (vars, sections, structuralSubModels)
end

function flattenComponent(
  inComponent::InstNode,
  prefix::ComponentRef,
  visibility::VisibilityType,
  outerBinding::Option{<:Binding},
  vars::Vector{VARIABLE},
  sections::Sections,
  #= Passed from the top level class. =#
  structuralSubModels::List{FLAT_MODEL};
  isTopLevel::Bool = false,
  )
  local comp_node::InstNode
  local c::Component
  local ty::ModelicaType
  local condition::Binding
  local cls::Class
  local vis::VisibilityType
  #=  Remove components that are only outer, and those removed by `break` (omc). =#
  if isvariant(inComponent, EMPTY_NODE) || isOnlyOuter(inComponent)
    return (vars, sections, structuralSubModels)
  end
  comp_node = resolveOuter(inComponent)
  c = component(comp_node)
  @match c begin
    TYPED_COMPONENT(condition = condition, ty = ty) => begin
      #=  Delete the component if it has a condition that's false. =#
      local deleted::Bool
      local per_element::Bool
      (deleted, per_element) = isDeletedComponent(condition, prefix, comp_node)
      _elementwiseNeeded()[] && return (vars, sections, structuralSubModels)
      if deleted
        if per_element
          push!(_deletedElementCrefs(), prefixCref(comp_node, TYPE_UNKNOWN(), nil, prefix))
        else
          deleteComponent(inComponent)
        end
        return (vars, sections, structuralSubModels)
      end
      cls = getClass(c.classInst)
      vis = if isProtected(inComponent)
        Visibility.PROTECTED
      else
        visibility
      end
      if isComplexComponent(ty)
        #= A complex component such as a model or a class
           Keep the component as a separate submodel when it is declared
           `structuralmode`, or when the separate-index-reduction flag splits
           every top-level component. The flag is gated on isTopLevel so it
           does not cascade into a submodel's own internals. =#
        if c.attributes.isStructuralMode == true ||
           (isTopLevel && Flags.isSet(Flags.NF_SEPARATE_INSTANTIATION))
          #@debug "FLATTEN A COMPLEX STRUCTURAL COMPONENT"
          #= Since this component is structural we do not flatten it.
             Instead we create a new FLAT_MODEL and add it to the list.
             If this component in turn has structural subcomponents these are added
             to the list of FlatModels for this component using recursion. =#
          local prefixOfComponent = fromNode(comp_node, ty)
          structuralSubModels =
            flatten(comp_node #= TODO: Or do we need some instantation specific stuff=#,
                    name(comp_node), prefix = prefixOfComponent, isTopLevel = false) <| structuralSubModels
        else
          (vars, sections) = flattenComplexComponent(
            comp_node,
            c,
            cls,
            ty,
            vis,
            outerBinding,
            prefix,
            vars,
            sections,
          )
        end
      else
        (vars, sections) = flattenSimpleComponent(
          comp_node,
          c,
          vis,
          outerBinding,
          getTypeAttributes(cls),
          prefix,
          vars,
          sections,
        )
      end
      ()
    end
    #@debug "Component deleted"
    DELETED_COMPONENT(__) => ()
    _ => begin
      #Error.assertion(false, getInstanceName() + " got unknown component", sourceInfo())
      @error "Got unknown component!"
      fail()
    end
  end
  return (vars, sections, structuralSubModels)
end

#= A ragged dimension (an expression, typeDimensionUntyped) for one element of the enclosing arrays
   of components: evaluated in the context of the element's cref, a binding from the arrays'
   modifier read for that element (omc: split indices resolved by the prefix). =#
function flattenRaggedDimensions(@nospecialize(ty::ModelicaType), cref::ComponentRef)::ModelicaType
  isArray(ty) || return ty
  any(d -> isvariant(d, DIMENSION_EXP) && !isLiteral(d.exp), arrayDims(ty)) || return ty
  return mapDims(ty, d -> flattenRaggedDimension(d, cref))
end

#= A dimension that reads a for-iterator (`zeros(3, a[i, 1])` in a for-equation, omc's FuncBuiltinFill3) has a size
   per iteration, not per element: left as it is. =#
function flattenRaggedDimension(dim::Dimension, cref::ComponentRef)::Dimension
  (isvariant(dim, DIMENSION_EXP) && !isLiteral(dim.exp) && !contains(dim.exp, isIterator)) || return dim
  local ctx = _elementContext()
  push!(ctx, cref)
  local e::Expression
  #= A dimension that does not evaluate (the expression itself) stays. =#
  (_, e) = evalExpChecked(dim.exp, EVALTARGET_IGNORE_ERRORS())
  pop!(ctx)
  return isLiteral(e) ? fromExp(e, dim.var) : dim
end

#= Components deleted in one element of an array of components, whose elements share the node
   (`A a[3](b = {false, true, false})` with `Real x if b`): a[1].x and a[3].x, not the node
   (omc deletedVars). Connections to them are removed (Connections.collect). =#
_deletedElementCrefs()::Vector{ComponentRef} =
  get!(() -> ComponentRef[], task_local_storage(), :NFFlattenDeletedElementCrefs)::Vector{ComponentRef}

"""
omc Flatten.checkDeletedVarRefs: a reference to a component deleted by a false condition
is an error, unless --allowNonStandardModelica=illegalConditionalContext. Run after the
connections are resolved (connects to deleted components are removed there).
"""
function checkDeletedVarRefs(flatModel::FLAT_MODEL)
  Flags.isConfigFlagSet(Flags.ALLOW_NON_STANDARD_MODELICA, "illegalConditionalContext") && return nothing
  for var in flatModel.variables
    checkDeletedVarRefsInBinding(var.binding, var.info)
    for attr in var.typeAttributes
      checkDeletedVarRefsInBinding(Util.tuple22(attr), var.info)
    end
  end
  for eq in Iterators.flatten((flatModel.equations, flatModel.initialEquations))
    local info::SourceInfo = source(eq)
    foldExp(eq, (e::Expression, arg::Nothing) -> (checkDeletedVarRefsInExp(e, info); arg), nothing, Nothing)
  end
  for alg in Iterators.flatten((flatModel.algorithms, flatModel.initialAlgorithms))
    for stmt in alg.statements
      local info::SourceInfo = stmt.source
      foldExp(stmt, (e::Expression, arg::Nothing) -> (checkDeletedVarRefsInExp(e, info); arg), nothing, Nothing)
    end
  end
  return nothing
end

function checkDeletedVarRefsInBinding(binding::Binding, info::SourceInfo)
  isBound(binding) && checkDeletedVarRefsInExp(getTypedExp(binding), info)
  return nothing
end

function checkDeletedVarRefsInExp(@nospecialize(exp::Expression), info::SourceInfo)
  fold(exp, (e::Expression, arg::Nothing) -> begin
    @match e begin
      CREF_EXPRESSION(__) where {isDeletedCref(e.cref)} => begin
        Error.addSourceMessage(Error.INVALID_DELETED_COMPONENT_CONTEXT, list(toString(e.cref)), info)
        fail()
      end
      _ => ()
    end
    arg
  end, nothing, Nothing)
  return nothing
end

"""
omc Flatten.isDeletedCref: the cref or one of its prefixes names a deleted component (the
whole node, or one element of an array of components).
"""
function isDeletedCref(cref::ComponentRef)::Bool
  local cr::ComponentRef = cref
  while isvariant(cr, COMPONENT_REF_CREF)
    local n::InstNode = node(cr)
    isComponent(n) && isDeleted(component(n)) && return true
    cr = rest(cr)
  end
  return isInDeletedElement(cref)
end

#= Set where a component inside an array of components flattened once (vectorized) needs that array flattened
   element by element: a ragged array of components (`_flattenRaggedArray`: Buildings' conExtWin[3] with
   opa.lay[nLay]), a condition that differs per element (`isDeletedComponent`: FFD rooms), a structural binding that
   does not evaluate over all elements (`flattenComplexComponent`: conPar[2] with 3 and 1 layers). The functions
   between return at once; the nearest enclosing vectorized `flattenArray` clears it and flattens its array element by
   element. =#
_elementwiseNeeded()::Base.RefValue{Bool} =
  get!(() -> Ref(false), task_local_storage(), :NFFlattenElementwiseNeeded)::Base.RefValue{Bool}

#= Whether a cref names (a part of) a component deleted in one element. =#
function isInDeletedElement(cref::ComponentRef)::Bool
  local deleted = _deletedElementCrefs()
  isempty(deleted) && return false
  local cr = cref
  while !isEmpty(cr)
    any(d -> isEqual(d, cr), deleted) && return true
    cr = rest(cr)
  end
  return false
end

#= Whether a component with a condition is deleted, and whether that is for this element of the
   enclosing arrays of components only: the condition is evaluated in the element's context, a
   binding from the arrays' modifier read for the element (omc flattens it with the prefix). =#
function isDeletedComponent(condition::Binding, prefix::ComponentRef, compNode::InstNode)::Tuple{Bool, Bool}
  local isDeleted::Bool = false
  local perElement::Bool = false
  local exp::Expression
  local cond::Binding
  if isBound(condition)
    cond = condition
    exp = getTypedExp(cond)
    local ctx = _elementContext()
    local cref = prefixCref(compNode, TYPE_UNKNOWN(), nil, prefix)
    local in_element = _hasEnclosingSubscripts(cref)
    in_element && push!(ctx, cref)
    local uses = _elementContextUses()
    local uses0 = uses[]
    try
      exp = evalExp(exp, EVALTARGET_CONDITION(Binding_getInfo(cond)))
    finally
      in_element && pop!(ctx)
    end
    perElement = uses[] != uses0
    exp = stripBindingInfo(exp)
    #=  Hack to make arrays work when all elements have the same value. =#
    if arrayAllEqual(exp)
      exp = arrayFirstScalar(exp)
    end
    isDeleted = begin
      @match exp begin
        BOOLEAN_EXPRESSION(__) => !exp.value

        #= Inside an array of components flattened once, a condition that differs per element is an array
           (Buildings' FFD rooms: `{true, true, false, false, false, false}`): the enclosing array element by
           element, where it is a Boolean (`_elementwiseNeeded`). =#
        ARRAY_EXPRESSION(__) where (isComplexArray2(prefix)) => begin
          _elementwiseNeeded()[] = true
          false
        end

        _ => begin
          Error.addSourceMessage(
            Error.CONDITIONAL_EXP_WITHOUT_VALUE,
            list(toString(exp)),
            Binding_getInfo(cond),
          )
          fail()
        end
      end
    end
  end
  return (isDeleted, perElement)
end

""" Recursively marks components as deleted. """
function deleteComponent(compNode::InstNode)
  local comp::Component

  #= @adrpo: don't delete the inner/outer node, it doesn't work! =#
  if isInnerOuterNode(compNode)
    return compNode
  end
  comp = component(compNode)
  compNode = updateComponent!(DELETED_COMPONENT(comp), compNode)
  deleteClassComponents(classInstance(comp))
  return compNode
end

function deleteClassComponents(clsNode::InstNode)
  local cls::Class = getClass(clsNode)
  local comps::Vector{InstNode}

  return  () = begin
    @match cls begin
      INSTANCED_CLASS(
        elements = CLASS_TREE_FLAT_TREE(components = comps),
      ) where {(!isType(cls.restriction))} => begin
        for i in eachindex(comps)
          local c = @inbounds comps[i]
          local node = deleteComponent(c)
          if node !== c
            @inbounds comps[i] = node
          end
        end
        ()
      end

      TYPED_DERIVED(__) => begin
        deleteClassComponents(cls.baseClass)
        ()
      end

      _ => ()
    end
  end
end

function isComplexComponent(ty::ModelicaType)::Bool
  @match ty begin
    TYPE_COMPLEX(complexTy = COMPLEX_EXTERNAL_OBJECT(__)) => false
    TYPE_COMPLEX(__) => true
    TYPE_ARRAY(__) => isComplexComponent(ty.elementType)

    _ => false
  end
end

function flattenSimpleComponent(
  n::InstNode,
  comp::Component,
  visibility::VisibilityType,
  outerBinding::Option{<:Binding},
  typeAttrs::List{<:Modifier},
  prefix::ComponentRef,
  vars::Vector{VARIABLE},
  sections::Sections,
)
  local comp_node::InstNode = n
  local name::ComponentRef
  local binding::Binding
  local ty
  local cmt::Option{SCode.COMMENT}
  local info::SourceInfo
  local comp_attr::Attributes
  local eq::Equation
  local ty_attrs::Vector{Tuple{String, Binding}}
  local var::VariabilityType
  local unfix::Bool
  ty = comp.ty
  binding = comp.binding
  comp_attr = comp.attributes
  cmt = comp.comment
  info = comp.info
  var = comp_attr.variability
  checkUnspecifiedEnumType(ty, comp_node, info)
  ty = flattenRaggedDimensions(ty, prefixCref(comp_node, TYPE_UNKNOWN(), nil, prefix))
  #= Negative dimensions are checked when flattening, a deleted component's are not (omc). =#
  for d in arrayDims(ty)
    verifyDimension(d, comp_node, info)
  end
  if isSome(outerBinding)
    @match SOME(binding) = outerBinding
    #= A structural parameter too: marked so by a use (a condition), yet without a value here when the record's
       binding did not evaluate (Buildings' ETS heat pump: `peak_internal = getPeak(...)` over parameters whose
       values are external functions'): omc has the field a parameter with fixed = false; here it was "Parameter
       ...peak_internal.eta has neither value nor start value". =#
    unfix = isUnbound(binding) && (var == Variability.PARAMETER || var == Variability.STRUCTURAL_PARAMETER)
  else
    binding = flattenBinding(binding, prefix)
    unfix = false
  end
  #= If the component is an array component with a binding and at least discrete variability,
     move the binding into an equation. This avoids having to scalarize the binding. =#
  if !Flags.isSet(Flags.NF_API)
    if isArray(ty) && isBound(binding) && var >= Variability.DISCRETE
      name = prefixCref(comp_node, ty, nil, prefix)
      eq = EQUATION_ARRAY_EQUALITY(
        CREF_EXPRESSION(ty, name),
        getTypedExp(binding),
        ty,
        info,
      )
      sections = prependEquation(eq, sections)
      binding = EMPTY_BINDING
    end
  end
  name = prefixScope(comp_node, ty, nil, prefix)
  ty_attrs = Tuple{String, Binding}[flattenTypeAttribute(m, name) for m in typeAttrs]
  #= Set fixed = true for parameters that are part of a record instance whose
     binding couldn't be split and was moved to an initial equation. =#
  if unfix
    ty_attrs = ArrayUtil.removeOnTrue("fixed", isTypeAttributeNamed, ty_attrs)
    ty_attrs = push!(
      ty_attrs,
      (
        "fixed",
        FLAT_BINDING(
          BOOLEAN_EXPRESSION(false),
          Variability.CONSTANT,
        )
      )
    )
  end
  local v::VARIABLE = VARIABLE(name, ty, binding, visibility, comp_attr, ty_attrs, cmt, info)
  #= The binding a constant or a fixed parameter needs (omc: not in checkModel or the API). =#
  if var < Variability.DISCRETE && !unfix && !isComplex(arrayElementType(ty)) &&
     !(Flags.isSet(Flags.NF_API) || Flags.getConfigBool(Flags.CHECK_MODEL))
    local verified::Binding = verifyBinding(v, var)
    if verified !== binding
      v = VARIABLE(name, ty, verified, visibility, comp_attr, ty_attrs, cmt, info)
    end
  end
  vars = push!(vars, v)
  return (vars, sections)
end

"""
omc Flatten.checkUnspecifiedEnumType: a component may not have the type enumeration(:).
"""
function checkUnspecifiedEnumType(ty::ModelicaType, node::InstNode, info::SourceInfo)
  if isEnumeration(ty) && listEmpty(ty.literals)
    Error.addSourceMessage(Error.UNSPECIFIED_ENUM_COMPONENT, list(name(node)), info)
    fail()
  end
  return nothing
end

"""
omc Flatten.verifyBinding: a constant must be fixed and have a binding; a fixed parameter
needs a binding or a start value. MLS 8.6: the start value can serve as the binding, with a
diagnostic; 3.7: the fallback value cannot. With
--allowNonStandardModelica=implicitParameterStartAttribute a parameter with neither gets its
type's default value (makeDefaultValue). Returns the variable's binding.
"""
function verifyBinding(v::VARIABLE, var::VariabilityType)::Binding
  if var > Variability.CONSTANT && isBound(v.binding)
    return v.binding
  end
  local fixed::Bool = true
  local fixed_binding::Binding = lookupTypeAttribute("fixed", v)
  if isBound(fixed_binding)
    local fixed_exp::Expression = tryEvalExp(getExp(fixed_binding))
    #= omc: a fixed that is not a Boolean literal is not checked. =#
    fixed_exp isa BOOLEAN_EXPRESSION || return v.binding
    fixed = fixed_exp.value
  end
  if var == Variability.CONSTANT
    if !fixed
      Error.addSourceMessage(Error.NON_FIXED_CONSTANT, list(toString(v.name)), v.info)
      fail()
    end
    if isUnbound(v.binding)
      Error.addSourceMessage(Error.NO_CONSTANT_BINDING, list(toString(v.name)), v.info)
      fail()
    end
  elseif fixed && isUnbound(v.binding)
    local start_binding::Binding = lookupTypeAttribute("start", v)
    if isBound(start_binding)
      Error.addSourceMessage(Error.UNBOUND_PARAMETER_WITH_START_VALUE_WARNING,
                             list(toString(v.name), toString(start_binding)), v.info)
    else
      Error.addSourceMessage(Error.UNBOUND_PARAMETER_ERROR, list(toString(v.name)), v.info)
      Flags.isConfigFlagSet(Flags.ALLOW_NON_STANDARD_MODELICA, "implicitParameterStartAttribute") || fail()
      local start_exp::Expression = makeDefaultValue(v.ty, evaluatedTypeAttribute("min", v),
                                                     evaluatedTypeAttribute("max", v))
      return FLAT_BINDING(start_exp, variability(start_exp))
    end
  end
  return v.binding
end

"""
A type attribute of the variable, evaluated (omc verifyBinding's eval_binding); nothing if unbound.
"""
function evaluatedTypeAttribute(attr::String, v::VARIABLE)::Union{Expression, Nothing}
  local b::Binding = lookupTypeAttribute(attr, v)
  return isBound(b) ? tryEvalExp(getExp(b)) : nothing
end

function flattenTypeAttribute(attr::Modifier, prefix::ComponentRef)::Tuple{String, Binding}
  local outAttr::Tuple{String, Binding}
  local bnd::Binding
  bnd = flattenBinding(binding(attr), prefix, true)
  outAttr = (name(attr), bnd)
  return outAttr
end

function isTypeAttributeNamed(name::String, attr::Tuple{<:String, Binding})::Bool
  local isNamed::Bool
  local attr_name::String
  (attr_name, _) = attr
  isNamed = name == attr_name
  return isNamed
end

function getRecordBindings(binding::Binding, comps::Vector{<:InstNode})::List{Binding}
  local recordBindings::List{Binding}
  local binding_exp::Expression
  local var::VariabilityType
  binding_exp = getTypedExp(binding)
  var = variability(binding)
  #=  Convert the expressions in the record expression into bindings. =#
  recordBindings = begin
    @match binding_exp begin
      RECORD_EXPRESSION(__) => begin
        list(if isEmpty(e)
          EMPTY_BINDING
        else
          FLAT_BINDING(e, var)
        end for e in binding_exp.elements)
      end

      #= An array of records (a vectorized component array, not scalarizing): field i is bound
         to the array of field i in each element (as omc's getRecordBindings). Scalarizing, each
         element gets its own subscripted binding, so an array here is a bug upstream. =#
      ARRAY_EXPRESSION(__) where (!Flags.isSet(Flags.FRONTEND_SCALARIZE) && isRecord(arrayElementType(typeOf(binding_exp)))) => begin
        list(FLAT_BINDING(nthRecordElement(i, binding_exp), var) for i in 1:length(comps))
      end

      _ => begin
        #= The binding for a record field might be Expression.EMPTY if it comes
           from an evaluated function call where it wasn't assigned a value. =#
        Error.assertion(
          false,
          getInstanceName() +
          " got non-record binding " +
          toString(binding_exp),
          sourceInfo(),
        )
        fail()
      end
    end
  end
  return recordBindings
end

"""
    chooseRecordBranches(exp::Expression) -> Expression

An array of records each chosen by a parameter condition (MSL 4 BaseStackData's
`cellData[Ns, Np] = {{if anyTrue(...) then cellDataDegraded else cellDataOriginal ...}}`):
each element the record its evaluated condition chooses, split into its fields, as omc
evaluates those conditions. A parameter condition that does not evaluate and reads no parameter of fixed = false:
the record of the branches' fields, each field an if-expression, where both branches are records of one type; `exp`
unchanged otherwise (omc's initial equation).
"""
function chooseRecordBranches(@nospecialize(exp::Expression))::Expression
  if exp isa ARRAY_EXPRESSION
    local elements = Expression[chooseRecordBranches(e) for e in exp.elements]
    return all(isRecordOrRecordArray, elements) ? ARRAY_EXPRESSION(exp.ty, elements, false) : exp
  elseif exp isa IF_EXPRESSION
    local cond = tryEvalExp(exp.condition)
    cond isa BOOLEAN_EXPRESSION && return chooseRecordBranches(splitRecordCref(cond.value ? exp.trueBranch : exp.falseBranch))
    #= Buildings' FlowControlled_m_flow: `eff(per(pressure = if per.havePressureCurve then per.pressure else
       flowParameters(V_flow = ..., dp = ...)))`, its condition of m_flow_nominal from the heat pump's external tables
       (omc evaluates those). As an initial equation the fields had no binding; the pump's curve parameters were 0 at
       the build ("x must be strictly increasing" in splineDerivatives). =#
    #= Only a parameter condition: one that reads a parameter the initialization computes (fixed = false) stays
       omc's initial equation, its value unknown before the initialization; a time-varying one stays one equation. =#
    (variability(exp.condition) <= Variability.NON_STRUCTURAL_PARAMETER &&
     !contains(exp.condition, _unfixedParameterCref)) || return exp
    local t::Expression = _recordOfBranch(exp.trueBranch)
    local f::Expression = _recordOfBranch(exp.falseBranch)
    (t isa RECORD_EXPRESSION && f isa RECORD_EXPRESSION && isEqual(t.ty, f.ty) &&
     length(t.elements) == length(f.elements)) || return exp
    return RECORD_EXPRESSION(t.path, t.ty, Expression[IF_EXPRESSION(exp.condition, a, b) for (a, b) in zip(t.elements, f.elements)])
  end
  return exp
end

"Whether `e` is a reference to a parameter of fixed = false (`chooseRecordBranches`)."
function _unfixedParameterCref(@nospecialize(e::Expression))::Bool
  return @match e begin
    CREF_EXPRESSION(cref = COMPONENT_REF_CREF(node = node)) where {isComponent(node)} => begin
      local comp = component(node)
      isParameter(comp) && !getFixedAttribute(comp)
    end
    _ => false
  end
end

"""
A branch of a record-valued if-expression as a record (`chooseRecordBranches`): a record reference's fields, a record
constructor's arguments (unevaluated); else the branch as it is.
"""
function _recordOfBranch(@nospecialize(branch::Expression))::Expression
  local r::Expression = chooseRecordBranches(splitRecordCref(branch))
  r isa CALL_EXPRESSION || return r
  return @match r.call begin
    TYPED_CALL(__) where {isRecordConstructor(r.call)} => toRecordExpression(r.call, typeOf(r))
    _ => r
  end
end

function flattenComplexComponent(
  node::InstNode,
  comp::Component,
  cls::Class,
  ty::ModelicaType,
  visibility::VisibilityType,
  outerBinding::Option{<:Binding},
  prefix::ComponentRef,
  vars::Vector{VARIABLE},
  sections::Sections,
)::Tuple{Vector{VARIABLE}, Sections}
  local dims::List{Dimension}
  local name::ComponentRef
  local binding::Binding
  local opt_binding::Option{Binding}
  local binding_exp::Expression
  local eq::Equation
  local comp_var::VariabilityType
  local binding_var::VariabilityType
  ty = flattenRaggedDimensions(ty, prefixCref(node, TYPE_UNKNOWN(), nil, prefix))
  dims = arrayDims(ty)
  binding = if isSome(outerBinding)
    Util.getOption(outerBinding)
  else
    getBinding(comp)
  end
  #= Create an equation if there's a binding on a complex component. =#
  if isExplicitlyBound(binding)
    binding = flattenBinding(binding, prefix)
    binding_exp = getTypedExp(binding)
    binding_var = variability(binding)
    comp_var = variability(comp)
    if comp_var <= Variability.STRUCTURAL_PARAMETER || binding_var <= Variability.STRUCTURAL_PARAMETER
      local evaluatedBindingExp::Expression
      if isComplexArray2(prefix)
        #= Inside an array of components flattened once, a binding read per element can fail to evaluate where the
           elements differ (`lay.material = {layers.material[i] for i in 1:size(layers.material, 1)}` of
           Buildings' conPar[2] with 3 and 1 layers: "evalRangeExp got invalid arguments (1, {3, 1})"): the
           enclosing array element by element (`_elementwiseNeeded`). =#
        ErrorExt.setCheckpoint("NFFlatten.flattenComplexComponent.structural")
        local evaluated::Bool
        (evaluated, evaluatedBindingExp) = evalExpChecked(binding_exp)
        if !evaluated
          ErrorExt.rollBack("NFFlatten.flattenComplexComponent.structural")
          _elementwiseNeeded()[] = true
          return (vars, sections)
        end
        ErrorExt.delCheckpoint("NFFlatten.flattenComplexComponent.structural")
      else
        evaluatedBindingExp = evalExp(binding_exp)
      end
      binding_exp = stripBindingInfo(evaluatedBindingExp)
    elseif binding_var == Variability.PARAMETER && isFinal(comp)
      #= A final parameter binding that does not evaluate is simplified: the expression is
         still valid, just not constant-folded (chained final parameter bindings with function
         calls); the messages of the attempt are dropped. =#
      ErrorExt.setCheckpoint("NFFlatten.flattenComplexComponent")
      local (ok::Bool, value::Expression) = evalExpChecked(binding_exp)
      if ok
        ErrorExt.delCheckpoint("NFFlatten.flattenComplexComponent")
        binding_exp = stripBindingInfo(value)
      else
        ErrorExt.rollBack("NFFlatten.flattenComplexComponent")
        binding_exp = simplify(binding_exp)
      end
    else
      #= Without its binding information, as the branches above (omc's binding expressions
         have none): a record under a BINDING_EXP was not split, its fields had no binding (MSL 4
         CCCV_StackRC's stackData.cellDataOriginal: constant CellType has no value). =#
      binding_exp = stripBindingInfo(simplify(binding_exp))
    end
    binding_exp = splitRecordCref(binding_exp)
    isRecordOrRecordArray(binding_exp) || (binding_exp = chooseRecordBranches(binding_exp))
    if !isRecordOrRecordArray(binding_exp)
      name = prefixCref(node, ty, nil, prefix)
      eq = EQUATION_EQUALITY(
        CREF_EXPRESSION(ty, name),
        binding_exp,
        ty,
        InstNode_info(node),
      )
      sections = prependEquation(
        eq,
        sections,
        comp_var <= Variability.PARAMETER,
      )
      opt_binding = SOME(EMPTY_BINDING)
    else
      binding = setTypedExp(binding_exp, binding)
      opt_binding = SOME(binding)
    end
  else
    opt_binding = NONE()
  end
  #= TODO: This will probably not work so well if the binding is an array that
     contains record non-literals. In that case we should probably
     create an equation for each non-literal in the array, and pass the
     rest on as usual. =#
  name = prefixScope(node, ty, nil, prefix)
  #= Flatten the class directly if the component is a scalar, otherwise scalarize it. =#
  if listEmpty(dims)
    (vars, sections) = flattenClass(cls, name, visibility, opt_binding, vars, sections, nil)
  else
    for d in dims
      verifyDimension(d, node, InstNode_info(node))
    end
    (vars, sections) = flattenArray(cls, dims, name, visibility, opt_binding, vars, sections, nil)
  end
  return (vars, sections)
end

function flattenArray(
  cls::Class,
  dimensions::List{<:Dimension},
  prefix::ComponentRef,
  visibility::VisibilityType,
  binding::Option{<:Binding},
  vars::Vector{VARIABLE},
  sections::Sections,
  subscripts::List{<:Subscript} = nil;
  elementwise::Bool = false,
  )::Tuple{Vector{VARIABLE}, Sections}
  # One instance for the argument types: the recursion passes Nil{Any} or Cons{Dimension}, Some or nothing,
  # and each combination compiled 78 ms.
  @nospecialize cls dimensions binding sections subscripts
  local dim::Dimension
  local rest_dims::List{Dimension}
  local sub_pre::ComponentRef
  local range_iter::RangeIterator
  local sub_exp::Expression
  local subs::List{Subscript}
  local vrs::Vector{VARIABLE}
  local sects::Sections
  #= Skip the array if any dimension is zero (omc): flattened once and vectorized, the
     class brought back elements that do not exist (MSL ClosedVolume's
     portsData[if use_portsData then nPorts else 0]: an unbound portsData.diameter). =#
  if any(isZero, dimensions)
    return (vars, sections)
  end
  #= if we don't scalarize flatten the class and vectorize it =#
  if !elementwise && !Flags.isSet(Flags.FRONTEND_SCALARIZE)
    local deletedBefore::Int = length(_deletedElementCrefs())
    (vrs, sects) = flattenClass(
      cls,
      prefix,
      visibility,
      binding,
      VARIABLE[],
      SECTIONS(Equation[], Equation[], ALGORITHM[], ALGORITHM[]),
      nil #= No structural submodels =#
    )
    #= A component inside needs this array element by element (`_elementwiseNeeded`, a ragged array of components
       inside this one); or a ragged class, an element's dimension from its own parameters (Buildings' MultiLayer
       lay[nLay] with SingleLayer's T[nSta]: `Real[3, {2, 1, 2}] lay.T`), has no array of its variables over the
       elements. =#
    local elementwiseNeeded = _elementwiseNeeded()
    if elementwiseNeeded[] || any(v -> _hasRaggedDimension(v.ty), vrs)
      elementwiseNeeded[] = false
      resize!(_deletedElementCrefs(), deletedBefore)
      return _flattenRaggedArray(cls, dimensions, prefix, visibility, binding, vars, sections, subscripts)
    end
    for v in vrs
      @assign v.ty = liftArrayLeftList(v.ty, dimensions)
      vars = push!(vars, v)
    end
     @match sects begin
       SECTIONS(__) => begin
         #= add dimensions to the types
            vectorize equations =#
         for eqn in sects.equations #listReverse(sects.equations)
           for veq in _vectorizeEquationSplit(eqn, dimensions, prefix)
             sections = prependEquation(veq, sections)
           end
         end
         for eqn in sects.initialEquations #listReverse(sects.initialEquations)
           for veq in _vectorizeEquationSplit(eqn, dimensions, prefix)
             sections = prependEquation(veq, sections, true)
           end
         end
         for alg in sects.algorithms #listReverse(sects.algorithms)
           sections = prependAlgorithm(
             vectorizeAlgorithm(alg, dimensions, prefix),
             sections,
           )
         end
         for alg in sects.initialAlgorithms #listReverse(sects.initialAlgorithms)
           sections = prependAlgorithm(
             vectorizeAlgorithm(alg, dimensions, prefix),
             sections,
             true,
           )
         end
         ()
       end
     end
    return (vars, sections)
  end
  if listEmpty(dimensions)
    subs = listReverse(subscripts)
    sub_pre = setSubscripts(subs, prefix)
    (vars, sections) = flattenClass(
      cls,
      sub_pre,
      visibility,
      subscriptBindingOpt(subs, binding),
      vars,
      sections,
      nil,
    )
  else
    @match Cons{Dimension}(dim, rest_dims) = dimensions
    range_iter = fromDim(dim)
    local elementwiseNeeded = _elementwiseNeeded()
    while hasNext(range_iter)
      (range_iter, sub_exp) = next(range_iter)
      (vars, sections) = flattenArray(
        cls,
        rest_dims,
        prefix,
        visibility,
        binding,
        vars,
        sections,
        Cons{SUBSCRIPT_INDEX}(SUBSCRIPT_INDEX(sub_exp), subscripts);
        elementwise = elementwise,
      )
      elementwiseNeeded[] && break
    end
  end
  return (vars, sections)
end

"""
A ragged array of components (`_hasRaggedDimension`) of a flatten with arrays kept: flattened element by element and
scalarized, as the scalarizing flatten writes it (`Real lay[1].T[1]`, ..., `der(lay[1].T[1]) = -lay[1].T[1]`), its
settings on meanwhile. Arrays per element (`Real[2] lay[1].T`) do not do: the backend reads a reference to an array
kept as an element of the variable named without the reference's subscripts (`lay.T`).
"""
function _flattenRaggedArray(cls::Class, dimensions::List{<:Dimension}, prefix::ComponentRef, visibility::VisibilityType,
                             binding::Option{<:Binding}, vars::Vector{VARIABLE}, sections::Sections,
                             subscripts::List{<:Subscript})::Tuple{Vector{VARIABLE}, Sections}
  #= Inside an array of components flattened once (`wal.opa.lay`, `wal[2]` without subscripts) an element's
     bindings and sizes are arrays over the enclosing array's elements (`wal.opa.layers.material[1]`, a record
     per `wal`: `lay[1].material` was bound to the array of each `wal`'s first material, `getRecordBindings`: "got
     non-record binding {Concrete(...), ...}"): that array element by element first (`_elementwiseNeeded`). =#
  if isComplexArray(prefix)
    _elementwiseNeeded()[] = true
    return (vars, sections)
  end
  local settings::Vector{Tuple{Flags.DebugFlag, Bool}} =
    [(f, Flags.isSet(f)) for f in (Flags.FRONTEND_SCALARIZE, Flags.NF_EXPAND_OPERATIONS, Flags.NF_EXPAND_FUNC_ARGS)]
  for (f, _) in settings
    FlagsUtil.set(f, true)
  end
  try
    local (vrs::Vector{VARIABLE}, sects::Sections) =
      flattenArray(cls, dimensions, prefix, visibility, binding, VARIABLE[],
                   SECTIONS(Equation[], Equation[], ALGORITHM[], ALGORITHM[]), subscripts; elementwise = true)
    for v in vrs
      scalarizeVariable(v, vars)
    end
    @match SECTIONS(__) = sects
    #= The connects as they are, for the connection handling after the flatten: scalarizeEquations, which runs after
       it otherwise, drops them (the connects inside Buildings' conExt[4] with opa.lay[nLay]: the flows defaulted to
       zero, 21 unknowns without an equation in Case600FF). Flattened element by element they are unrolled. =#
    for eq in sects.equations
      isvariant(eq, EQUATION_CONNECT) && (sections = prependEquation(eq, sections))
    end
    for eq in scalarizeEquations(sects.equations)
      sections = prependEquation(eq, sections)
    end
    for eq in scalarizeEquations(sects.initialEquations)
      sections = prependEquation(eq, sections, true)
    end
    for alg in sects.algorithms
      sections = prependAlgorithm(scalarizeAlgorithm(alg), sections)
    end
    for alg in sects.initialAlgorithms
      sections = prependAlgorithm(scalarizeAlgorithm(alg), sections, true)
    end
  finally
    for (f, value) in settings
      FlagsUtil.set(f, value)
    end
  end
  return (vars, sections)
end

"""
Whether `ty` has a ragged dimension: its sizes per element of the enclosing arrays of components, an array
(`flattenRaggedDimension` in the context of an array of components flattened once, `{2, 1, 2}`).
"""
function _hasRaggedDimension(@nospecialize(ty::ModelicaType))::Bool
  isArray(ty) || return false
  return any(d -> isvariant(d, DIMENSION_EXP) && isArray(typeOf(d.exp)), arrayDims(ty))
end

#= As omc's vectorizeEquation: the connects (and connection calls) of an arrayed component are
   unrolled for the connection handling (splitForLoop2); the rest stays a loop. The iterators
   are in the subscripts of the prefix parts (c[$i1].a), so the unrolling replaces them in all
   parts (_unrollForEquation!), not with replaceIteratorList. =#
function _vectorizeEquationSplit(eqn::Equation, dimensions::List, prefix::ComponentRef)::Vector{Equation}
  local veq = vectorizeEquation(eqn, dimensions, prefix)
  if isvariant(veq, EQUATION_FOR) &&
     (contains(veq, isConnectEq) || foldExp(veq, (e::Expression, acc::Bool) -> acc || contains(e, _isConnectionCall), false, Bool))
    local (connects, rest) = splitForLoop2(Equation[veq])
    local out = Equation[]
    for c in connects
      _unrollForEquation!(out, c)
    end
    return append!(out, rest)
  end
  return Equation[veq]
end

function vectorizeEquation(
  eqn::Equation,
  dimensions::List,
  prefix::ComponentRef,
)::Equation
  @match eqn begin
    #=  convert simple equality of crefs to array equality; not one of a subscripted cref: the subscript is the
        instance's own (`pin_p.v = plug_p.pin[k].v` with `k` per instance), which the array equality of the
        whole component array would read as a slice (`plugToPin_p.plug_p.pin[{1, 2, 3}].v`); and not one with a
        cref outside the component array (`t0 = time`), which stays a scalar =#
    EQUATION_EQUALITY(
      lhs = CREF_EXPRESSION(__),
      rhs = CREF_EXPRESSION(__),
    ) where (isVectorizedWhole(eqn.lhs.cref, prefix) && isVectorizedWhole(eqn.rhs.cref, prefix)) => begin
      EQUATION_ARRAY_EQUALITY(
        eqn.lhs,
        eqn.rhs,
        liftArrayLeftList(eqn.ty, dimensions),
        eqn.source,
      )
    end
    #=  wrap general equation into one for loop per dimension (omc's vectorizeEquationGeneric) =#
    _ => begin
      local (iters, ranges, subs) = makeIterators(prefix, dimensions, nextIteratorIndex(eqn))
      local subsInOrder::List{Subscript} = listReverse(subs)
      local element::Equation = elementBindingEquation(eqn, dimensions, subsInOrder)
      local mappedEq = mapExp(element, (@nospecialize(x::Expression),) -> addIterator(x, prefix, subsInOrder))
      for (iter, range) in zip(iters, ranges)
        mappedEq = EQUATION_FOR(iter, SOME(range), Equation[mappedEq], source(eqn))
      end
      mappedEq
    end
  end
end

"""
    elementBindingEquation(eqn, dimensions, subscripts)

`eqn` of a component array of `dimensions`, as the equation of the element at `subscripts` (the iterators of the
vectorization). The binding equation of an array field whose value is a modifier over the whole component array
(`C c[3](r = {f(i) for i in 1:3})` with `Real r[3]`: `c.r = {f(i) for i in 1:3}`, a `Real[3, 3]` value) has the
component array's dimensions first in its value; the element's value is the value at the subscripts. Any other
equation is returned as it is.
"""
function elementBindingEquation(eqn::Equation, dimensions::List, subscripts::List{Subscript})::Equation
  isvariant(eqn, EQUATION_ARRAY_EQUALITY) || return eqn
  local own::Int = listLength(arrayDims(typeOf(eqn.lhs)))
  listLength(arrayDims(typeOf(eqn.rhs))) == own + listLength(dimensions) || return eqn
  return EQUATION_ARRAY_EQUALITY(eqn.lhs, applySubscripts(subscripts, eqn.rhs), eqn.ty, eqn.source)
end

function vectorizeAlgorithm(
  alg::ALGORITHM,
  dimensions::List{Dimension},
  prefix::ComponentRef
)::ALGORITHM
  #=  let simple assignment as is =#
  if length(alg.statements) == 1
    local stmt = alg.statements[1]
    if isvariant(stmt, ALG_ASSIGNMENT) && stmt.lhs isa CREF_EXPRESSION && stmt.rhs isa CREF_EXPRESSION &&
       isVectorizedWhole(stmt.lhs.cref, prefix) && isVectorizedWhole(stmt.rhs.cref, prefix)
      return alg
    end
  end
  #=  wrap general algorithm into one for loop per dimension (as omc's vectorizeAlgorithm) =#
  local (iters, ranges, subs) = makeIterators(prefix, dimensions, nextIteratorIndex(alg.statements))
  local subsInOrder::List{Subscript} = listReverse(subs)
  local body = mapExpList(alg.statements, (x) -> addIterator(x, prefix, subsInOrder))
  for (iter, range) in zip(iters, ranges)
    body = Statement[ALG_FOR(iter, SOME(range), body, alg.source)]
  end
  return ALGORITHM(body, alg.source)
end

"""
    isBelow(cref, prefix)

Whether `cref` is a reference to something inside the component `prefix`: one of the parts before its last is
`prefix` (the part `mergeIterator` gives the iterators' subscripts).
"""
function isBelow(cref::ComponentRef, prefix::ComponentRef)::Bool
  isvariant(cref, COMPONENT_REF_CREF) || return false
  local rest::ComponentRef = cref.restCref
  while isvariant(rest, COMPONENT_REF_CREF)
    isEqual(rest, prefix) && return true
    rest = rest.restCref
  end
  return false
end

"""
    isVectorizedWhole(cref, prefix)

Whether `cref`, in an equation of the component array `prefix`, is an array once the component array is vectorized
and may stand in an array equality as it is: inside the component (`isBelow`), without subscripts of its own, and a
component at every level below `prefix`. A constant of a package local to the component (`res.Medium.h_default` of
`replaceable package Medium`) is one value, not one per element: `res.port_a.h_outflow = res.Medium.h_default` as an
array equality became `Real[10] = 45300.945` (Buildings' PartialResistance with `each allowFlowReversal = false`).
"""
isVectorizedWhole(cref::ComponentRef, prefix::ComponentRef)::Bool =
  !hasSubscripts(cref) && isBelow(cref, prefix) && _componentsDownTo(cref, prefix)

"Whether each part of `cref` above `prefix` (`isBelow`) names a component, not a class (a package)."
function _componentsDownTo(cref::ComponentRef, prefix::ComponentRef)::Bool
  local cr::ComponentRef = cref
  while isvariant(cr, COMPONENT_REF_CREF) && !isEqual(cr, prefix)
    isComponent(cr.node) || return false
    cr = cr.restCref
  end
  return true
end

"""
    vectorizationIndex(iterator)

The index `N` of an iterator `\$iN` that the vectorization of a component array made (`makeIterators`); 0 for any
other iterator.
"""
function vectorizationIndex(iterator::InstNode)::Int
  local n::String = name(iterator)
  return startswith(n, "\$i") ? something(tryparse(Int, SubString(n, 3)), 0) : 0
end

"""
    nextIteratorIndex(eqn)
    nextIteratorIndex(statements)

The first index free for the iterators of a vectorization around `eqn` (the statements of an algorithm): one after
the highest of the for-loops `eqn` already is, those of the component arrays inside this one (`filter[m]` with
`transferFunction[na]`: `\$i1` over `na`, `\$i2` over `m`). The loops are told apart by the iterators' nodes here, by
their names in the flat model a backend reads.
"""
function nextIteratorIndex(@nospecialize(eqn::Equation))::Int
  local index::Int = 1
  while isvariant(eqn, EQUATION_FOR) && vectorizationIndex(eqn.iterator) > 0
    index = max(index, vectorizationIndex(eqn.iterator) + 1)
    length(eqn.body) == 1 || break
    eqn = eqn.body[1]
  end
  return index
end

function nextIteratorIndex(statements::Vector{Statement})::Int
  local index::Int = 1
  while length(statements) == 1 && isvariant(statements[1], ALG_FOR) &&
        vectorizationIndex(statements[1].iterator) > 0
    index = max(index, vectorizationIndex(statements[1].iterator) + 1)
    statements = statements[1].body
  end
  return index
end

function makeIterators(prefix::ComponentRef,
                       dimensions::List{Dimension},
                       index::Int = 1)
  #Outputs
  local iterators::List{InstNode} = nil
  local ranges::List{Expression} = nil
  local subscripts::List{Subscript} = nil
  #Locals
  local prefix_node::InstNode
  local iter::InstNode
  local range::Expression
  local sub::Subscript
  prefix_node = node(prefix)
  for dim in dimensions
    iter = newIndexedIterator(index, TYPE_INTEGER(), InstNode_info(prefix_node))
    iterators = iter <| iterators
    index = index + 1
    range = makeRange(INTEGER_EXPRESSION(1), NONE(), sizeExp(dim))
    ranges = range <| ranges;
    sub = SUBSCRIPT_INDEX(CREF_EXPRESSION(TYPE_INTEGER(), makeIterator(iter, TYPE_INTEGER())));
    subscripts = sub <| subscripts;
  end
  return (iterators,ranges,subscripts)
end

function addIterator(
  exp::Expression,
  prefix::ComponentRef,
  subscripts::List{<:Subscript},
)::Expression
  exp = map(
    exp,
    (@nospecialize(exp::Expression),) -> addIterator_traverse(exp, prefix, subscripts),
  )
  return exp
end

function addIterator_traverse(
  exp::Expression,
  prefix::ComponentRef,
  subscripts::List{<:Subscript},
  )::Expression
  if exp isa CREF_EXPRESSION && isBelow(exp.cref, prefix)
    @assign exp.cref = mergeIterator(exp.cref, prefix, subscripts)
  end
  return exp
end

#= Appends the iterator subscripts to the part of cref that is the vectorized prefix (omc's
   NFFlatten.mergeIterator). applySubscripts would fill the outermost part with free
   dimensions instead, the wrong part when component arrays are nested. =#
function mergeIterator(
  cref::ComponentRef,
  ref::ComponentRef,
  subscripts::List{<:Subscript},
)::ComponentRef
  @match cref begin
    COMPONENT_REF_CREF(__) => begin
      if isEqual(cref, ref)
        COMPONENT_REF_CREF(cref.node, listAppend(cref.subscripts, subscripts), cref.ty, cref.origin, cref.restCref)
      else
        COMPONENT_REF_CREF(cref.node, cref.subscripts, cref.ty, cref.origin, mergeIterator(cref.restCref, ref, subscripts))
      end
    end
    _ => cref
  end
end

function subscriptBindingOpt(
  subscripts::List{<:Subscript},
  binding::Option{<:Binding},
)::Option{Binding}
  local b::Binding
  local exp::Expression
  local ty::ModelicaType
  if isSome(binding)
    @match SOME(b) = binding
    binding = begin
      @match b begin
        TYPED_BINDING(bindingExp = exp, bindingType = ty) => begin
          bindingExp = applySubscripts(subscripts, exp)
          bindingType = arrayElementType(ty)
          b = TYPED_BINDING(bindingExp,
                        bindingType,
                        b.variability,
                        b.eachType,
                        b.evaluated,
                        true,#isFlattened,
                        b.info)
          SOME(b)
        end

        FLAT_BINDING(bindingExp = exp) => begin
          @assign b.bindingExp = applySubscripts(subscripts, exp)
          SOME(b)
        end

        _ => binding
      end
    end
  end
  return binding
end

@nospecialized function flattenBinding(
  binding::Binding,
  prefix::ComponentRef
)::Binding
  flattenBinding(binding, prefix, false)
end

@nospecialized function flattenBinding(
  binding::Binding,
  prefix::ComponentRef,
  isTypeAttribute::Bool
  )
  binding = begin
    @match binding begin
      UNBOUND(__) => binding
      TYPED_BINDING(__) => begin
        if binding.isFlattened
          return binding
        end
        bindingExp =
          flattenBindingExp(binding.bindingExp, prefix, isTypeAttribute)
        isFlattened = true
        TYPED_BINDING(bindingExp,
                      binding.bindingType,
                      binding.variability,
                      binding.eachType,
                      binding.evaluated,
                      isFlattened,
                      binding.info)
      end

      CEVAL_BINDING(__) => EMPTY_BINDING

      FLAT_BINDING(__) => binding

      INVALID_BINDING(__) => begin
        #= CEVAL_BINDINGs are temporary bindings generated by the constant
           evaluation and no longer needed after flattening. =#
        Error.addTotalMessages(binding.errors)
        fail()
      end
      _ => begin
        #Error.assertion(false, getInstanceName() + " got untyped binding.", sourceInfo())
        @error "Untyped binding!"
        fail()
      end
    end
  end
  return binding
end

function flattenBindingExp(
  @nospecialize(exp::Expression),
  prefix::ComponentRef,
  isTypeAttribute::Bool = false
)::Expression
  local outExp::Expression
  local parents::List{InstNode}
  outExp = begin
    @match exp begin
      BINDING_EXP(exp = outExp) => begin
        parents = listRest(exp.parents)
        if !exp.isEach
          if isTypeAttribute && !isempty(parents)
            parents = listRest(parents)
          end
          if !isempty(parents)
            outExp = flattenBindingExp2(outExp, prefix, parents)
          end
        end
        e = flattenExp(outExp, prefix)
        e
      end
      _ => exp
    end
  end
  return outExp
end

"""
TODO:
Optimize this function
"""
function flattenBindingExp2(
  @nospecialize(exp::Expression),
  prefix::ComponentRef,
  parents::List{InstNode},
)::Expression
  local outExp::Expression = exp
  local binding_level::Int = 0
  local subs::List{Subscript}
  local pre::ComponentRef = prefix
  local pre_node::InstNode
  local par::InstNode
  par = listHead(parents)
  if isComponent(par) && !isEmpty(pre)
    pre_node = node(pre)
    while !refEqual(pre_node, par)
      pre = rest(pre)
      if isEmpty(pre)
        return outExp
      end
      pre_node = node(pre)
    end
  end
  for parent in parents
    binding_level = binding_level + dimensionCount(getType(parent))
  end
  if binding_level > 0
    #= OMC 1.16: listAppend(listReverse(s) for s in subscriptsAll(pre)) and
       List.firstN_reverse, written for subscriptsAll leaf part first (its docstring); this
       port's subscriptsAll returns the root part first, hence the listReverse of the parts.
       (The port had firstN without either reversal: right for nested 1-D parents, transposed
       for a multi-dimensional parent, a[2, 3](p = {{1, 2, 3}, {4, 5, 6}}).) =#
    local subsT = list(listReverse(s) for s in listReverse(subscriptsAll(pre)) if !(s isa Nil))
    subs = list(Base.collect(Iterators.flatten(subsT))...)
    binding_level = min(binding_level, listLength(subs))
    subs = listReverse(ListUtil.firstN(subs, binding_level, Subscript))
    outExp = applySubscripts(subs, exp)
  end
  #= TODO: Optimize this, making a list of all subscripts in the prefix when
     only a few are needed is unnecessary. =#
  return outExp
end

@nospecialized function flattenExp(exp::Expression, prefix::ComponentRef)
  exp = map(exp, (@nospecialize(x::Expression),) -> flattenExp_traverse(x, prefix))
  return exp
end

@nospecialized function flattenExp_traverse(exp::Expression, prefix::ComponentRef)
  exp = begin
    @match exp begin
      CREF_EXPRESSION(__) => begin
        expCref = transferSubscripts(prefix, exp.cref)
        #= A ragged dimension of the element the cref names (flattenRaggedDimension), in the cref's own type too:
           its expansion reads that (`der(lay[1].T) = -lay[1].T` of `T[nSta]` in `lay[3]`: "invalid range lay.nSta"). =#
        if isvariant(expCref, COMPONENT_REF_CREF)
          expCref = COMPONENT_REF_CREF(expCref.node, expCref.subscripts, flattenRaggedDimensions(expCref.ty, expCref),
                                       expCref.origin, expCref.restCref)
        end
        exp = CREF_EXPRESSION(flattenRaggedDimensions(exp.ty, expCref), expCref)
      end

      BINDING_EXP(__) => flattenBindingExp(exp, prefix)

      _ => exp
    end
    return exp
  end
end

function flattenSections(
  sections::Sections,
  prefix::ComponentRef,
  accumSections::Sections,
)::Sections
  local eq::Vector{Equation}
  local ieq::Vector{Equation}
  local alg::Vector{ALGORITHM}
  local ialg::Vector{ALGORITHM}
  @match sections begin
    SECTIONS(__) => begin
      eq = flattenEquations(sections.equations, prefix)
      ieq = flattenEquations(sections.initialEquations, prefix)
      alg = flattenAlgorithms(sections.algorithms, prefix)
      ialg = flattenAlgorithms(sections.initialAlgorithms, prefix)
      accumSections = appendSections!(eq, ieq, alg, ialg, accumSections)
      ()
    end
    _ => ()
  end
  return accumSections
end

function flattenEquations(eql::Vector{Equation}, prefix::ComponentRef)
  local equations::Vector{Equation} = Equation[]
  for eq in eql
    equations = flattenEquation(eq, prefix, equations)
    #= a for-equation whose range differs per element: the enclosing array element by element (unrollForLoop) =#
    (isvariant(eq, EQUATION_FOR) && _elementwiseNeeded()[]) && break
  end
  return equations
end

function flattenEquation(
  @nospecialize(eq::Equation),
  prefix::ComponentRef,
  inEquations::Vector{Equation},
  )
  equations = begin
    local e1::Expression
    local e2::Expression
    local e3::Expression
    local eql::Vector{Equation}
    @match eq begin
      EQUATION_EQUALITY(__) => begin
        e1 = flattenExp(eq.lhs, prefix)
        e2 = flattenExp(eq.rhs, prefix)
        #= its type's ragged dimensions for the element at `prefix` (`der(T) = -T` of `T[nSta]` in `lay[1]`): later
           evaluated for the class's node, the sizes of all the elements (`Real[{2, 1, 2}]`) =#
        push!(inEquations, EQUATION_EQUALITY(e1, e2, flattenRaggedDimensions(eq.ty, prefix), eq.source))
      end
      EQUATION_FOR(__) => begin
        eql = if Flags.isSet(Flags.FRONTEND_SCALARIZE)
          unrollForLoop(eq, prefix, inEquations)
        else
          splitForLoop(eq, prefix, inEquations)
        end
        eql
      end
      EQUATION_CONNECT(__) => begin
        e1 = flattenExp(eq.lhs, prefix)
        e2 = flattenExp(eq.rhs, prefix)
        push!(inEquations, EQUATION_CONNECT(e1, e2, eq.source))
      end
      EQUATION_IF(__) => flattenIfEquation(eq, prefix, inEquations)
      EQUATION_WHEN(__) => begin
        @assign eq.branches = EquationBranch[flattenEqBranch(b, prefix) for b in eq.branches]
        push!(inEquations, eq)
      end
      EQUATION_ASSERT(__) => begin
        e1 = flattenExp(eq.condition, prefix)
        e2 = flattenExp(eq.message, prefix)
        e3 = flattenExp(eq.level, prefix)
        push!(inEquations, EQUATION_ASSERT(e1, e2, e3, eq.source))
      end
      EQUATION_TERMINATE(__) => begin
        e1 = flattenExp(eq.message, prefix)
        push!(inEquations, EQUATION_TERMINATE(e1, eq.source))
      end
      EQUATION_REINIT(__) => begin
        e1 = flattenExp(eq.cref, prefix)
        e2 = flattenExp(eq.reinitExp, prefix)
        push!(inEquations, EQUATION_REINIT(e1, e2, eq.source))
      end
      EQUATION_NORETCALL(__) => begin
        e1 = flattenExp(eq.exp, prefix)
        push!(inEquations, EQUATION_NORETCALL(e1, eq.source))
      end
      _ => push!(inEquations, eq)
    end
  end
  return equations
end

function flattenIfEquation(
  @nospecialize(eq::Equation),
  prefix::ComponentRef,
  equations::Vector{Equation},
)
  local branch::EquationBranch
  local branches::Vector{EquationBranch}
  local bl::Vector{EquationBranch} = EquationBranch[]
  local cond::Expression
  local eql::Vector{Equation}
  local var::VariabilityType
  local has_connect::Bool
  local src::SourceInfo
  local target::EvalTarget
  @match EQUATION_IF(branches = branches, source = src) = eq
  has_connect = contains(eq, isConnectEq)
  #= Print errors for unbound constants/parameters if the if-equation contains
     connects, since we must select a branch in that case. =#
  target = if has_connect
    EVALTARGET_GENERIC(Equation_info(eq))
  else
    EVALTARGET_IGNORE_ERRORS()
  end
  while !isempty(branches)
    @match [branch, branches...] = branches
    bl = begin
      @match branch begin
        EQUATION_BRANCH(cond, var, eql) => begin
          #=  Flatten the condition and body of the branch. =#
          cond = flattenExp(cond, prefix)
          eql = flattenEquations(eql, prefix)
          #=  Evaluate structural conditions. Not scalarizing, a condition with a for-loop
              iterator is kept (the iterator has no value here; omc's flattenIfEquation). =#
          if var <= Variability.STRUCTURAL_PARAMETER &&
             (has_connect || Flags.isSet(Flags.FRONTEND_SCALARIZE) || !contains(cond, isIterator))
            local cond0 = cond
            #= Kept when it cannot be evaluated (an external function's value, Buildings' heat
               pump data); with connects it must be (omc flattenIfEquation, tryEvalExp). =#
            cond = tryEvalExp(cond, target)
            #= Not scalarizing, an arrayed component's condition is its elements' values: the
               if-equation stays, vectorized and unrolled, its branch picked per element
               (_unrollForEquation!). =#
            if !Flags.isSet(Flags.FRONTEND_SCALARIZE) && cond isa ARRAY_EXPRESSION
              cond = cond0
            elseif !isBoolean(cond) && has_connect
              Error.addInternalError(
                "Failed to evaluate branch condition in if equation containing connect equations: `" +
                toString(cond) +
                "`",
                Equation_info(eq),
              )
              fail()
            end
          end
          #=  Conditions in an if-equation that contains connects must be possible to evaluate. =#
          if isTrue(cond)           #=  The condition is true and the branch will thus always be selected =#
            #=  if reached, so we can discard the remaining branches.          =#
            branches = EquationBranch[]
            if isempty(bl) #= If we haven't collected any other branches yet, replace the if-equation with this branch.=#
              #= In place: the caller ignores the return value (vcat rebound the local and dropped the branch). =#
              append!(equations, eql)
            else
              bl = push!(bl, makeBranch(cond, eql, var))
            end
          elseif !isFalse(cond)
            push!(bl, makeBranch(cond, eql, var))
          end
          #= Otherwise, append this branch.
             Only add the branch to the list of branches if the condition is not
             literal false, otherwise just drop it since it will never trigger. =#
          bl
        end
          EQUATION_INVALID_BRANCH(
          branch = EQUATION_BRANCH(
            condition = cond,
            conditionVar = var,
          ),
        ) where {(has_connect)} => begin
          #= An invalid branch must have a false condition, anything else is an error. =#
          if var <= Variability.STRUCTURAL_PARAMETER
            cond = evalExp(cond, target)
          end
          if !isFalse(cond)
            triggerErrors(branch)
          end
          bl
        end
        _ => push!(bl, branch)
      end
    end
  end
  #= Add the flattened if-equation to the list of equations if there are any
     branches still remaining. =#
  if !isempty(bl)
    equations = push!(equations, EQUATION_IF(bl, src))
    return equations
  end
  return equations
end

function isConnectEq(eq::Equation)::Bool

  local fn::MODELICA_FUNCTION
  @match eq begin
    EQUATION_CONNECT(__) => true

    EQUATION_NORETCALL(
      exp = CALL_EXPRESSION(call = TYPED_CALL(fn = fn)),
    ) => AbsynUtil.pathFirstIdent(name(fn)) == "Connections"

    _ => false
  end
end

function flattenEqBranch(
  @nospecialize(branch::EquationBranch),
  prefix::ComponentRef,
)::EquationBranch
  local exp::Expression
  local eql::Vector{Equation}
  local var::VariabilityType
  @match EQUATION_BRANCH(exp, var, eql) = branch
  exp = flattenExp(exp, prefix)
  eql = flattenEquations(eql, prefix)
  branch = makeBranch(exp, eql, var)
  return branch
end

"""
 Unrolls an equational for-loop.
"""
function unrollForLoop(forLoop::Equation, prefix::ComponentRef, equations::Vector{Equation})
  local iter::InstNode
  local body::Vector{Equation}
  local unrolled_body::Vector{Equation}
  local range::Expression
  local range_iter::RangeIterator
  local val::Expression
  @match EQUATION_FOR(iterator = iter, range = SOME(range), body = body) = forLoop
  #= Unroll the loop by replacing the iterator with each of its values
     in the for loop body. =#
  range = flattenExp(range, prefix)
  range = evalExp(range, EVALTARGET_RANGE(Equation_info(forLoop)))
  #= Inside an array of components flattened once, a range that differs per element (MultiLayer's
     `for i in 1:nLay - 1 loop connect(...)` in Buildings' conExt[4] with opa.lay[nLay]: "got invalid range
     1:{0, 1, 2}"): the enclosing array element by element (`_elementwiseNeeded`). =#
  if _rangeOverElements(range) && isComplexArray2(prefix)
    _elementwiseNeeded()[] = true
    return equations
  end
  range_iter = RangeIterator_fromExp(range)
  while hasNext(range_iter)
    (range_iter, val) = next(range_iter)
    #= Unroll.
       Note that this function will call mapExp for several elements in the compiler(!) =#
    unrolled_body = replaceIteratorList(body, iter, val)
    unrolled_body = flattenEquations(unrolled_body, prefix)
    equations = append!(equations, unrolled_body)
  end
  return equations
end

"Whether a bound of the range `range` is an array: one bound per element of an array of components."
function _rangeOverElements(@nospecialize(range::Expression))::Bool
  range isa RANGE_EXPRESSION || return false
  (range.start isa ARRAY_EXPRESSION || range.stop isa ARRAY_EXPRESSION) && return true
  return isSome(range.step) && (Util.getOption(range.step) isa ARRAY_EXPRESSION)
end

function splitForLoop(
  forLoop::Equation,
  prefix::ComponentRef,
  equations::Vector{Equation},
  )::Vector{Equation}
  local iter::InstNode
  local range::Option{Expression}
  local body::Vector{Equation}
  local connects::Vector{Equation}
  local non_connects::Vector{Equation}
  local src::SourceInfo
  @match EQUATION_FOR(iter, range, body, src) = forLoop
  #= Split the body before flattening it (omc flattens first): the part with connects or
     connection calls, also inside if-equations whose conditions use the iterator, is
     unrolled and flattened per iteration with the iterator bound (omc -d=-nfScalarize
     fails on ). The rest is flattened as the body
     of the kept loop, where branch selection also drops emptied if-equations. =#
  (connects, non_connects) = splitForLoop2(body)
  if !isempty(connects)
    equations = unrollForLoop(EQUATION_FOR(iter, range, connects, src), prefix, equations)
  end
  non_connects = flattenEquations(non_connects, prefix)
  if !isempty(non_connects)
    equations = push!(equations, EQUATION_FOR(iter, range, non_connects, src))
  end
  return equations
end

function splitForLoop2(forBody::Vector{Equation})::Tuple{Vector{Equation}, Vector{Equation}}
  local nonConnects::Vector{Equation} = Equation[]
  local connects::Vector{Equation} =  Equation[]
  local conns::Vector{Equation}
  local nconns::Vector{Equation}
  for eq in forBody
    @match eq begin
      EQUATION_CONNECT(__) => begin
        connects = push!(connects, eq)
        ()
      end
      EQUATION_FOR(__) => begin
        (conns, nconns) = splitForLoop2(eq.body)
        if !isempty(conns)
          connects = push!(connects,
                           EQUATION_FOR(eq.iterator, eq.range, conns, eq.source),
                           )
        end
        if !isempty(nconns)
          nonConnects = push!(nonConnects,
                              EQUATION_FOR(eq.iterator, eq.range, nconns, eq.source),
                              )
        end
        ()
      end
      _ => begin
        #= Equations that contain a connect or a connection call (Connections.*, inStream,
           actualStream, cardinality) are resolved per scalar: unroll them (omc's splitForLoop2). =#
        if contains(eq, isConnectEq) ||
           foldExp(eq, (e::Expression, acc::Bool) -> acc || contains(e, _isConnectionCall), false, Bool)
          connects = push!(connects, eq)
        else
          nonConnects = push!(nonConnects, eq)
        end
        ()
      end
    end
  end
  return (connects, nonConnects)
end

#= omc's Expression.isConnectionCall: a Connections operator, a stream operator or cardinality. =#
function _isConnectionCall(exp::Expression)::Bool
  exp isa CALL_EXPRESSION || return false
  local call = exp.call
  local nm = if isvariant(call, TYPED_CALL)
    AbsynUtil.pathString(name(call.fn))
  elseif isvariant(call, UNTYPED_CALL) || isvariant(call, ARG_TYPED_CALL)
    toString(call.ref)
  else
    ""
  end
  return nm in ("inStream", "actualStream", "cardinality") || startswith(nm, "Connections.")
end

function flattenAlgorithms(
  algorithms::Vector{ALGORITHM},
  prefix::ComponentRef)
  local outAlgorithms::Vector{ALGORITHM} = ALGORITHM[]
  for alg in algorithms
    @assign alg.statements = flattenAlgorithmStatements(alg.statements, prefix)
    #= omc's CheckModel relies on the element source to know whether a certain algorithm comes from
       an array component, otherwise is will miscount the number of equations. =#
    if hasSubscripts(prefix)
      @assign alg.source = addElementSourceArrayPrefix(alg.source, prefix)
    end
    push!(outAlgorithms, alg)
  end
  return outAlgorithms
end

function flattenAlgorithmStatements(
  stmtl::Vector{Statement},
  prefix::ComponentRef,
)::Vector{Statement}
  local out::Vector{Statement} = Statement[]
  for s in stmtl
    out = flattenAlgorithmStatement(s, prefix, out)
  end
  return out
end

function flattenAlgorithmStatement(
  @nospecialize(stmt::Statement),
  prefix::ComponentRef,
  outStatements::Vector{Statement},
)::Vector{Statement}
  outStatements = begin
    @unsafematch stmt begin
      ALG_FOR(__) => begin
        local unrolled = tryUnrollAlgorithmForLoop(stmt, prefix)
        if unrolled === nothing
          push!(outStatements, mapExp(stmt, (@nospecialize(x::Expression),) -> flattenExp(x, prefix)))
        else
          append!(outStatements, unrolled)
        end
      end
      _ => push!(outStatements, mapExp(stmt, (@nospecialize(x::Expression),) -> flattenExp(x, prefix)))
    end
  end
  return outStatements
end

const ALG_UNROLL_MAX_ITERATIONS = 16

"""
  Conservative unroller for algorithm-level for-loops. Mirrors the
  equation-level `unrollForLoop`. Returns the unrolled statements when all of
  the following hold:

  - the for-loop has a present range that evaluates to a literal integer
    range,
  - the iteration count is at most `ALG_UNROLL_MAX_ITERATIONS` (avoid code
    blowup on `for i in 1:N` with large `N`),
  - the body does not contain `break` or `return` at any depth, which
    would become semantically detached from any loop after unrolling.

  Returns `nothing` if any condition fails; the caller then keeps the
  for-loop intact (only flattening its inner expressions).

  The body is deep-copied before each iterator substitution because
  `mapExp` on `ALG_WHEN` / `ALG_IF` / `ALG_FOR` mutates their branch / body
  fields in place; without the copy the second and subsequent iterations
  would see the first iteration's substituted body.
"""
function tryUnrollAlgorithmForLoop(
  forStmt::Statement,
  prefix::ComponentRef,
)::Union{Vector{Statement}, Nothing}
  if !Flags.isSet(Flags.FRONTEND_SCALARIZE)
    return nothing
  end
  if !isSome(forStmt.range)
    return nothing
  end
  local iter::InstNode = forStmt.iterator
  local body::Vector{Statement} = forStmt.body
  local range::Expression = flattenExp(Util.getOption(forStmt.range), prefix)
  if !_isIntegerLiteralRange(range)
    return nothing
  end
  local rangeIter::RangeIterator = RangeIterator_fromExp(range)
  local nIters::Int = _intRangeIterations(rangeIter)
  if nIters < 0 || nIters > ALG_UNROLL_MAX_ITERATIONS
    return nothing
  end
  if _bodyHasBreakOrReturn(body)
    return nothing
  end
  local out::Vector{Statement} = Statement[]
  local val::Expression
  while hasNext(rangeIter)
    (rangeIter, val) = next(rangeIter)
    local snapshot::Vector{Statement} = deepcopy(body)
    local substituted::Vector{Statement} = replaceIteratorList(snapshot, iter, val)
    for s in substituted
      push!(out, mapExp(s, (x) -> flattenExp(x, prefix)))
    end
  end
  return out
end

function _isIntegerLiteralRange(@nospecialize(range::Expression))::Bool
  return begin
    @unsafematch range begin
      RANGE_EXPRESSION(
        start = INTEGER_EXPRESSION(__),
        step = NONE(),
        stop = INTEGER_EXPRESSION(__),
      ) => true
      RANGE_EXPRESSION(
        start = INTEGER_EXPRESSION(__),
        step = SOME(INTEGER_EXPRESSION(__)),
        stop = INTEGER_EXPRESSION(__),
      ) => true
      _ => false
    end
  end
end

"""
  Returns the number of iterations of an integer-typed range, or -1 if the
  range is not an integer literal range.
"""
function _intRangeIterations(@nospecialize(rangeIter::RangeIterator))::Int
  return begin
    @unsafematch rangeIter begin
      RANGEITERATOR_INT_RANGE(__) => max(0, rangeIter.last - rangeIter.current + 1)
      RANGEITERATOR_INT_STEP_RANGE(__) => begin
        if rangeIter.stepsize == 0
          -1
        elseif rangeIter.stepsize > 0
          rangeIter.last < rangeIter.current ? 0 : (rangeIter.last - rangeIter.current) ÷ rangeIter.stepsize + 1
        else
          rangeIter.current < rangeIter.last ? 0 : (rangeIter.current - rangeIter.last) ÷ (-rangeIter.stepsize) + 1
        end
      end
      _ => -1
    end
  end
end

"""
  True iff `body` contains an `ALG_BREAK` or `ALG_RETURN` at any nesting
  depth. Unrolling those changes semantics because the break/return would
  become lexically detached from any enclosing loop.
"""
function _bodyHasBreakOrReturn(body::Vector{Statement})::Bool
  for s in body
    if _stmtHasBreakOrReturn(s)
      return true
    end
  end
  return false
end

function _stmtHasBreakOrReturn(@nospecialize(stmt::Statement))::Bool
  return begin
    @unsafematch stmt begin
      ALG_BREAK(__) => true
      ALG_RETURN(__) => true
      ALG_IF(__) => _branchesHaveBreakOrReturn(stmt.branches)
      ALG_WHEN(__) => _branchesHaveBreakOrReturn(stmt.branches)
      ALG_FOR(__) => _bodyHasBreakOrReturn(stmt.body)
      ALG_WHILE(__) => _bodyHasBreakOrReturn(stmt.body)
      ALG_FAILURE(__) => _bodyHasBreakOrReturn(stmt.body)
      _ => false
    end
  end
end

function _branchesHaveBreakOrReturn(
  branches::Vector{Tuple{Expression, Vector{Statement}}},
)::Bool
  for (_, body) in branches
    if _bodyHasBreakOrReturn(body)
      return true
    end
  end
  return false
end

function addElementSourceArrayPrefix(
  source::SourceInfo,
  ::ComponentRef,
)::SourceInfo
  #= The backend does not use a component prefix in the element source
     (a plain SourceInfo), so the source is returned unchanged. =#
  return source
end

""" Generates the connect equations and adds them to the equation list """
function resolveConnections(flatModel::FLAT_MODEL, name::String)::FLAT_MODEL
  local conns::CONNECTIONS
  local conn_eql::Vector{Equation}
  local csets::ConnectionSets.Sets
  local csets_array::Vector{List{CONNECTOR}}
  local ctable::CardinalityTable.Table
  local broken::BrokenEdges = nil
  #=  get the connections from the model =#
  @EXECSTAT "  rc:collect" (flatModel, conns) = collect(flatModel)
  #=  Elaborate expandable connectors.=#
  @EXECSTAT "  rc:elaborate" (flatModel, conns) = elaborate(flatModel, conns)
  #= handle overconstrained connections
     - build the graph
     - evaluate the Connections.* operators
     - generate the equations to replace the broken connects
     - return the broken connects + the equations =#
  if System.getHasOverconstrainedConnectors()
    @EXECSTAT "  rc:overconstrained" (flatModel, broken) = handleOverconstrainedConnections(flatModel, conns, name)
  end
  #=  add the broken connections  =#
  conns = addBroken(broken, conns)
  #=  build the sets, check the broken connects =#
  @EXECSTAT "  rc:fromConnections" csets = ConnectionSets.fromConnections(conns)
  @EXECSTAT "  rc:extractSets" (csets_array, _) = ConnectionSets.extractSets(csets)
  #=  generate the equations =#
  @EXECSTAT "  rc:generateEquations" conn_eql = generateEquations(csets_array) #=In NFConnectEquations=#
  #=  not scalarizing: the scalar connection equations as for-equations where they differ only in affine subscripts =#
  if !Flags.isSet(Flags.FRONTEND_SCALARIZE)
    @EXECSTAT "  rc:reroll" conn_eql = rerollConnectEquations(conn_eql)
  end
  #=  append the equalityConstraint call equations for the broken connects =#
  if System.getHasOverconstrainedConnectors()
    local flatBrokenEQL = listArray(ListUtil.flatten(ListUtil.map(broken, Util.tuple33, List{Equation}), Equation))
    conn_eql = vcat(conn_eql, flatBrokenEQL)
  end
  #=  add the equations to the flat model=#
  @assign begin
    flatModel.equations = vcat(conn_eql, flatModel.equations)
    flatModel.variables = VARIABLE[v for v in flatModel.variables if isPresent(v)]
  end
  @EXECSTAT "  rc:cardinality" ctable = CardinalityTable.fromConnections(conns)
  #=  Evaluate any connection operators if they're used. =#
  if System.getHasStreamConnectors() || System.getUsesCardinality()
    @EXECSTAT "  rc:connOperators" flatModel = evaluateConnectionOperators(flatModel, csets, csets_array, ctable)
  end
  return flatModel
end

function evaluateConnectionOperators(
  flatModel::FLAT_MODEL,
  sets::ConnectionSets.Sets,
  setsArray::Vector{<:List{<:CONNECTOR}},
  ctable::CardinalityTable.Table,
)::FLAT_MODEL
  @assign begin
    flatModel.variables =
      VARIABLE[evaluateBindingConnOp(c, sets, setsArray, ctable) for c in flatModel.variables]
    flatModel.equations =
      evaluateEquationsConnOp(flatModel.equations, sets, setsArray, ctable)
    flatModel.initialEquations =
      evaluateEquationsConnOp(flatModel.initialEquations, sets, setsArray, ctable)
  end
  #= TODO: Implement evaluation for algorithm sections. =#
  return flatModel
end

function evaluateBindingConnOp(
  var::VARIABLE,
  sets#=::ConnectionSets.Sets=#,
  setsArray::Vector{<:List{<:CONNECTOR}},
  ctable::CardinalityTable.Table,
)::VARIABLE
  local binding::Binding
  local exp::Expression
  local eval_exp::Expression
  @match var begin
    VARIABLE(
      binding = binding && TYPED_BINDING(bindingExp = exp),
    ) => begin
      eval_exp = evaluateOperators(exp, sets, setsArray, ctable)
      if !referenceEq(exp, eval_exp)
        @assign binding.bindingExp = eval_exp
        @assign var.binding = binding
      end
      ()
    end

    _ => ()
  end
  return var
end

function evaluateEquationsConnOp(
  equations::Vector{Equation},
  sets#=::ConnectionSets.Sets=#,
  setsArray::Vector{<:List{<:CONNECTOR}},
  ctable::CardinalityTable.Table,
)
  equations = [
    mapExp(
      eq,
      (@nospecialize(expArg::Expression),) -> evaluateOperators(
        expArg,
        sets,
        setsArray,
        ctable,
      ),
    ) for eq in equations
  ]
  return equations
end

function collectComponentFuncs(var::VARIABLE, funcs::FunctionTree)::FunctionTree
  @match var begin
    VARIABLE(__) => begin
      funcs = collectTypeFuncs(var.ty, funcs)
      funcs = collectBindingFuncs(var.binding, funcs)
      for attr in var.typeAttributes
        funcs = collectBindingFuncs(Util.tuple22(attr), funcs)
      end
      ()
    end
  end
  return funcs
end

function collectBindingFuncs(binding::Binding, funcs::FunctionTree)::FunctionTree
  if isExplicitlyBound(binding)
    funcs = collectExpFuncs(getTypedExp(binding), funcs)
  end
  return funcs
end

function collectTypeFuncs(ty::ModelicaType, funcs::FunctionTree)::FunctionTree
   local con::InstNode
   local de::InstNode
   @match ty begin
     TYPE_ARRAY(__) => begin
       funcs = foldExpList(ty.dimensions, collectExpFuncs_traverse, funcs, FunctionTree)
       funcs = collectTypeFuncs(ty.elementType, funcs)
       ()
     end

     TYPE_FUNCTION(__) => begin
       funcs = flattenFunction(functionOf(ty), funcs)
       ()
     end

     TYPE_COMPLEX(
       complexTy = COMPLEX_EXTERNAL_OBJECT(constructor = con, destructor = de),
     ) => begin
       #= Collect external object structors. =#
       funcs = collectStructor(con, funcs)
       funcs = collectStructor(de, funcs)
       ()
     end

     TYPE_COMPLEX(complexTy = COMPLEX_RECORD(constructor = con)) => begin
       #= Collect record constructors. =#
       funcs = collectStructor(con, funcs)
       ()
     end
     _ => ()
   end
  return funcs
end

function collectStructor(node::InstNode, funcs::FunctionTree)::FunctionTree
  local cache::CachedData
  cache = getFuncCache(node)
   @match cache begin
     C_FUNCTION(__) => begin
       for fn in cache.funcs
         funcs = flattenFunction(fn, funcs)
       end
       ()
     end

     _ => ()
   end
  return funcs
end

function collectEquationFuncs(@nospecialize(eq::Equation),
                              @nospecialize(funcs::FunctionTree))
  @match eq begin
    EQUATION_EQUALITY(__) => begin
      funcs = collectExpFuncs(eq.lhs, funcs)
      funcs = collectExpFuncs(eq.rhs, funcs)
      funcs = collectTypeFuncs(eq.ty, funcs)
      ()
    end
    EQUATION_ARRAY_EQUALITY(__) => begin
      #=  Lhs is always a cref, no need to check it. =#
      funcs = collectExpFuncs(eq.rhs, funcs)
      funcs = collectTypeFuncs(eq.ty, funcs)
      ()
    end
    EQUATION_FOR(__) => begin
      #= For equations are always unrolled, so functions in the range doesn't
         matter since they are always evaluated. =#
      funcs = ArrayUtil.fold(eq.body, collectEquationFuncs, funcs, FunctionTree)
      ()
    end
    EQUATION_IF(__) => begin
      funcs = ArrayUtil.fold(eq.branches, collectEqBranchFuncs, funcs, FunctionTree)
      ()
    end
    EQUATION_WHEN(__) => begin
      funcs = ArrayUtil.fold(eq.branches, collectEqBranchFuncs, funcs, FunctionTree)
      ()
    end
    EQUATION_ASSERT(__) => begin
      funcs = collectExpFuncs(eq.condition, funcs)
      funcs = collectExpFuncs(eq.message, funcs)
      funcs = collectExpFuncs(eq.level, funcs)
      ()
    end
    EQUATION_TERMINATE(__) => begin
      funcs = collectExpFuncs(eq.message, funcs)
      ()
    end
    EQUATION_REINIT(__) => begin
      funcs = collectExpFuncs(eq.reinitExp, funcs)
      ()
    end
    EQUATION_NORETCALL(__) => begin
      funcs = collectExpFuncs(eq.exp, funcs)
      ()
    end
    _ => ()
  end
  return funcs
end

function collectEqBranchFuncs(
  @nospecialize(branch::EquationBranch),
  @nospecialize(funcs::FunctionTree),
  )::FunctionTree
  @match branch begin
    EQUATION_BRANCH(__) => begin
      funcs = collectExpFuncs(branch.condition, funcs)
      funcs = ArrayUtil.fold(branch.body, collectEquationFuncs, funcs, FunctionTree)
      ()
    end
    _ => ()
  end
  return funcs
end

function collectAlgorithmFuncs(alg::ALGORITHM, funcs::FunctionTree)::FunctionTree
  funcs = ArrayUtil.fold(alg.statements, collectStatementFuncs, funcs, FunctionTree)
  return funcs
end

function collectStatementFuncs(@nospecialize(stmt::Statement), funcs::FunctionTree)::FunctionTree
  @match stmt begin
    ALG_ASSIGNMENT(__) => begin
      funcs = collectExpFuncs(stmt.lhs, funcs)
      funcs = collectExpFuncs(stmt.rhs, funcs)
      funcs = collectTypeFuncs(stmt.ty, funcs)
      ()
    end

    ALG_FOR(__) => begin
      funcs = ArrayUtil.fold(stmt.body, collectStatementFuncs, funcs, FunctionTree)
      funcs = collectExpFuncs(Util.getOption(stmt.range), funcs)
      ()
    end

    ALG_IF(__) => begin
      funcs = ArrayUtil.fold(stmt.branches, collectStmtBranchFuncs, funcs, FunctionTree)
      ()
    end

    ALG_WHEN(__) => begin
      funcs = ArrayUtil.fold(stmt.branches, collectStmtBranchFuncs, funcs, FunctionTree)
      ()
    end

    ALG_ASSERT(__) => begin
      funcs = collectExpFuncs(stmt.condition, funcs)
      funcs = collectExpFuncs(stmt.message, funcs)
      funcs = collectExpFuncs(stmt.level, funcs)
      ()
    end

    ALG_TERMINATE(__) => begin
      funcs = collectExpFuncs(stmt.message, funcs)
      ()
    end

    ALG_REINIT(__) => begin
      funcs = collectExpFuncs(stmt.reinitExp, funcs)
      ()
    end

    ALG_NORETCALL(__) => begin
      funcs = collectExpFuncs(stmt.exp, funcs)
      ()
    end

    ALG_WHILE(__) => begin
      funcs = collectExpFuncs(stmt.condition, funcs)
      funcs = ArrayUtil.fold(stmt.body, collectStatementFuncs, funcs, FunctionTree)
      ()
    end

    _ => ()
  end
  return funcs
end

function collectStmtBranchFuncs(
  branch::Tuple{Expression, Vector{Statement}},
  funcs::FunctionTree,
)::FunctionTree
  funcs = collectExpFuncs(Util.tuple21(branch), funcs)
  funcs = ArrayUtil.fold(Util.tuple22(branch), collectStatementFuncs, funcs, FunctionTree)
  return funcs
end

function collectExpFuncs(exp::Expression, funcs::FunctionTree)::FunctionTree
  funcs = fold(exp, collectExpFuncs_traverse, funcs, FunctionTree)
  return funcs
end

function collectExpFuncs_traverse(exp::Expression, funcs::FunctionTree)::FunctionTree
   @match exp begin
     CALL_EXPRESSION(__) => begin
       funcs = flattenFunction(typedFunction(exp.call), funcs)
       ()
     end
     CREF_EXPRESSION(__) => begin
       funcs = collectTypeFuncs(exp.ty, funcs)
       ()
     end
     RECORD_EXPRESSION(__) => begin
       funcs = collectTypeFuncs(exp.ty, funcs)
       ()
     end
     PARTIAL_FUNCTION_APPLICATION_EXPRESSION(__) => begin
       for f in getRefCache(exp.fn)
         funcs = flattenFunction(f, funcs)
       end
       ()
     end
     _ => ()
   end
  return funcs
end

function flattenFunction(func::MODELICA_FUNCTION, funcs::FunctionTree)::FunctionTree
  local fn::MODELICA_FUNCTION = func
  if !isCollected(fn)
    fn = evaluateFunction(fn)
    simplifyFunction(fn)
    collect(fn)
    if !isPartial(fn.node)
      funcs = FunctionTreeImpl.add(funcs, name(fn), fn)
      funcs = collectClassFunctions(fn.node, funcs)
      for fn_der in fn.derivatives
        for der_fn in getCachedFuncs(fn_der.derivativeFn)
          funcs = flattenFunction(der_fn, funcs)
        end
      end
      for fn_inv in fn.inverses
        funcs = collectExpFuncs(fn_inv.inverseCall, funcs)
      end
    end
  end
  return funcs
end

function collectClassFunctions(clsNode::InstNode, funcs::FunctionTree)::FunctionTree
  local cls::Class
  local cls_tree::ClassTree
  local sections::Sections
  local comp::Component
  local binding::Binding
  cls = getClass(clsNode)
  @match cls begin
    INSTANCED_CLASS(
      elements = cls_tree && CLASS_TREE_FLAT_TREE(__),
      sections = sections,
    ) => begin
      for c in cls_tree.components
        comp = component(c)
        funcs = collectTypeFuncs(getType(comp), funcs)
        binding = getBinding(comp)
        if isExplicitlyBound(binding)
          funcs = collectExpFuncs(getTypedExp(binding), funcs)
        end
      end
      @match sections begin
        SECTIONS(__) => begin
          funcs = ArrayUtil.fold(sections.algorithms, collectAlgorithmFuncs, funcs, FunctionTree)
          ()
        end

        _ => ()
      end
      ()
    end

    TYPED_DERIVED(__) => begin
      funcs = collectClassFunctions(cls.baseClass, funcs)
      ()
    end

    _ => ()
  end
  return funcs
end
