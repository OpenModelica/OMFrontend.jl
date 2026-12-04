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

@nospecializeinfer function simplify(@nospecialize(exp::Expression))
  local tmp::Expression = begin
    @match exp begin
      CREF_EXPRESSION(__) => begin
        local expCref = simplifySubscripts(exp.cref)
        #= Reuse the node when the cref did not simplify; the subscripted type
           is then unchanged too, so no rebuild is needed. =#
        if referenceEq(expCref, exp.cref)
          exp
        else
          CREF_EXPRESSION(getSubscriptedType(expCref), expCref)
        end
      end

      ARRAY_EXPRESSION(__) => begin
        expElements = mapPreservingEq(exp.elements, simplify)
        if referenceEq(expElements, exp.elements)
          exp
        else
          ARRAY_EXPRESSION(exp.ty, expElements, exp.literal)
        end
      end

      RANGE_EXPRESSION(__) => simplifyRange(exp)

      RECORD_EXPRESSION(__) => begin
        simplifyRecord(exp)
        exp
      end

      CALL_EXPRESSION(__) => simplifyCall(exp)

      SIZE_EXPRESSION(__) => simplifySize(exp)

      BINARY_EXPRESSION(__) => begin
        seb = simplifyBinary(exp)
        seb
      end

      UNARY_EXPRESSION(__) => simplifyUnary(exp)

      LBINARY_EXPRESSION(__) => simplifyLogicBinary(exp)

      LUNARY_EXPRESSION(__) => simplifyLogicUnary(exp)

      RELATION_EXPRESSION(__) => simplifyRelation(exp)

      IF_EXPRESSION(__) => simplifyIf(exp)

      CAST_EXPRESSION(__) => begin
        local se = simplify(exp.exp)
        local c = simplifyCast(se, exp.ty)
        (referenceEq(se, exp.exp) && c isa CAST_EXPRESSION) ? exp : c
      end

      UNBOX_EXPRESSION(__) => begin
        local se = simplify(exp.exp)
        referenceEq(se, exp.exp) ? exp : UNBOX_EXPRESSION(se, exp.ty)
      end

      SUBSCRIPTED_EXP_EXPRESSION(__) => simplifySubscriptedExp(exp)

      TUPLE_ELEMENT_EXPRESSION(__) => simplifyTupleElement(exp)

      BOX_EXPRESSION(__) => begin
        local se = simplify(exp.exp)
        referenceEq(se, exp.exp) ? exp : BOX_EXPRESSION(se)
      end

      MUTABLE_EXPRESSION(__) => simplify(P_Pointer.access(exp.exp))
      _ => exp
    end
  end
  return tmp
end

function simplifyOpt(exp::Option{<:Expression})
  local e::Expression
   exp = begin
    @match exp begin
      SOME(e) => SOME(simplify(e))

      _ => exp
    end
  end
  return exp
end

@nospecializeinfer function simplifyRange(@nospecialize(range::Expression))
  local exp::Expression

  local start_exp1::Expression
  local stop_exp1::Expression
  local start_exp2::Expression
  local stop_exp2::Expression
  local step_exp1::Option{Expression}
  local step_exp2::Option{Expression}
  local ty::ModelicaType

  @match RANGE_EXPRESSION(
    ty = ty,
    start = start_exp1,
    step = step_exp1,
    stop = stop_exp1,
  ) = range
   start_exp2 = simplify(start_exp1)
   step_exp2 = simplifyOpt(step_exp1)
   stop_exp2 = simplify(stop_exp1)
  if referenceEq(start_exp1, start_exp2) &&
     referenceEq(step_exp1, step_exp2) &&
     referenceEq(stop_exp1, stop_exp2)
     exp = range
  else
     ty = getRangeType(
      start_exp2,
      step_exp2,
      stop_exp2,
      arrayElementType(ty),
      AbsynUtil.dummyInfo,
    )
     exp = RANGE_EXPRESSION(ty, start_exp2, step_exp2, stop_exp2)
  end
  return exp
end

@nospecializeinfer function simplifyCall(@nospecialize(callExp::Expression))
  local call::Call
  local args::Vector{Expression}
  local builtin::Bool
  local is_pure::Bool
  @match CALL_EXPRESSION(call = call) = callExp
  callExp = begin
    @match call begin
      TYPED_CALL(arguments = args) where {(!isExternal(call))} => begin
        local origArgs = args
        if Flags.isSet(Flags.NF_EXPAND_FUNC_ARGS)
          args = mapPreservingEq(args, (@nospecialize(arg::Expression),) -> hasArrayCall(arg) ? arg : Base.first(expand(arg)))
        end
        #=  HACK, TODO, FIXME! handle DynamicSelect properly in OMEdit, then disable this stuff! =#
        if Flags.isSet(Flags.NF_API) && !Flags.isSet(Flags.NF_API_DYNAMIC_SELECT)
          if stringEq(
            "DynamicSelect",
            AbsynUtil.pathString(nameConsiderBuiltin(call.fn)),
          )
            #= The static expression, the first argument (args is a Vector). =#
            return simplify(args[1])
          end
        end
        args = mapPreservingEq(args, simplify)
        local changed = !referenceEq(args, origArgs)
        if changed
          call = TYPED_CALL(call.fn, call.ty, call.var, args, call.attributes)
        end
        builtin = isBuiltin(call.fn)
        is_pure = !isImpure(call.fn)
        #= Use Ceval for builtin pure functions with literal arguments. =#
        if builtin
          local scalarize = Flags.isSet(Flags.FRONTEND_SCALARIZE)
          #= A scalar result is evaluated with arrays kept too (omc evaluates every such call): a parameter's
             `0.2 * div(200, 2)` stayed a call, and the backend took the event function for one of a variable
             (MSL RealFFT1's f_max_FFT: a sample interval of 0). An array result is not: it stays the call. =#
          if (is_pure && ArrayUtil.all(args, isLiteral)) && isScalar(call.ty)
            callExp = evalCall(call, EVALTARGET_IGNORE_ERRORS())
            callExp = isEvalFailure(callExp) ? CALL_EXPRESSION(call) : stripBindingInfo(callExp)
          elseif scalarize
            callExp = simplify(nameConsiderBuiltin(call.fn), args, call)
          elseif changed
            #= Arrays kept: the builtin call is not expanded, but it keeps its simplified arguments (an
               iterator's MUTABLE_EXPRESSION read to its value, see expandArrayConstructor). =#
            callExp = CALL_EXPRESSION(call)
          end
        elseif Flags.isSet(Flags.NF_EVAL_CONST_ARG_FUNCS) &&
               is_pure &&
               ArrayUtil.all(args, isLiteral)
          callExp = simplifyCall2(call)
        else
          callExp = changed ? CALL_EXPRESSION(call) : callExp
        end
        #= do not expand builtin calls if we should not scalarize
           nothing =#
        callExp
      end

      #= An external call: its arguments simplified (an iterator's value read), the call kept. =#
      TYPED_CALL(arguments = args) => begin
        local simplified = mapPreservingEq(args, simplify)
        referenceEq(simplified, args) ? callExp :
          CALL_EXPRESSION(TYPED_CALL(call.fn, call.ty, call.var, simplified, call.attributes))
      end

      TYPED_ARRAY_CONSTRUCTOR(__) => simplifyArrayConstructor(call)

      TYPED_REDUCTION(__) => simplifyReduction(call)

      _ => callExp
    end
  end
  return callExp
end

"""
omc SimplifyExp.simplifyReduction: one iterator over an empty range is the reduction's default value, over one
element the expression for that element; a reduction of constants and structural parameters is evaluated (a
for-equation's subscript `T[sum(nSta[k] for k in 1:i - 1) + j]` stayed `T[sum({3, 2}[k] for k in 1:0) + 1]`).
Any other keeps its form, its parts simplified.
"""
function simplifyReduction(call::Call)::Expression
  local iters::List{Tuple{InstNode, Expression}} =
    list((Util.tuple21(i), simplify(Util.tuple22(i))) for i in call.iters)
  if listLength(iters) == 1
    local (iter::InstNode, range::Expression) = listHead(iters)
    local range_ty::ModelicaType = typeOf(range)
    if isArray(range_ty) && listLength(arrayDims(range_ty)) == 1 && isKnown(listHead(arrayDims(range_ty)))
      local n::Int = size(listHead(arrayDims(range_ty)))
      if n == 0 && isSome(call.defaultExp)
        return Util.getOption(call.defaultExp)
      elseif n == 1
        local (elements::Expression, expanded::Bool) = expand(range)
        if expanded
          return simplify(replaceIterator(call.exp, iter, arrayScalarElement(elements)))
        end
      end
    end
  end
  if call.var <= Variability.STRUCTURAL_PARAMETER
    return tryEvalExp(CALL_EXPRESSION(call))
  end
  @assign call.exp = simplify(call.exp)
  @assign call.iters = iters
  return CALL_EXPRESSION(call)
end

const CONST_FOLD_CACHE = Dict{String,Expression}()
const CONST_FOLD_CACHE_LOCK = ReentrantLock()

function simplifyCall2(call::Call)
  local outExp::Expression
  local key = toString(CALL_EXPRESSION(call))
  local hit = lock(() -> get(CONST_FOLD_CACHE, key, nothing), CONST_FOLD_CACHE_LOCK)
  if hit !== nothing
    return hit
  end
  ErrorExt.setCheckpoint(getInstanceName())
  outExp = evalCall(call, EVALTARGET_IGNORE_ERRORS())
  if isEvalFailure(outExp)
    if Flags.isSet(Flags.FAILTRACE)
      ErrorExt.delCheckpoint(getInstanceName())
      #= omc's getInstanceName() is this function's name; MetaModelica's returns a placeholder. =#
      println("- NFSimplifyExp.simplifyCall failed to evaluate " + toString(call))
    else
      ErrorExt.rollBack(getInstanceName())
    end
    return CALL_EXPRESSION(call)
  end
  outExp = stripBindingInfo(outExp)
  ErrorExt.delCheckpoint(getInstanceName())
  lock(() -> CONST_FOLD_CACHE[key] = outExp, CONST_FOLD_CACHE_LOCK)
  return outExp
end

function simplify(
  name::Absyn.Path,
  args::Vector{Expression},
  call::Call,
)
  local exp::Expression
  exp = begin
    @match AbsynUtil.pathFirstIdent(name) begin
      "cat" => begin
        (exp, _) = expandBuiltinCat(args, call)
        isEvalFailure(exp) ? CALL_EXPRESSION(call) : exp
      end
      "sum" => simplifySumProduct(Base.first(args), call, #=isSum=# true)
      "product" => simplifySumProduct(Base.first(args), call, #=isSum=# false)
      "transpose" => simplifyTranspose(Base.first(args), call)
      _ => CALL_EXPRESSION(call)
    end
  end
  return exp
end

function simplifySumProduct(arg::Expression, call::Call, isSum::Bool)
  local exp::Expression

  local expanded::Bool
  local args::Vector{Expression}
  local ty::ModelicaType
  local op::OPERATOR

  (exp, expanded) = expand(arg)
  if expanded
    args = listArray(arrayScalarElements(exp))
    ty = arrayElementType(typeOf(arg))
    if isempty(args)
      exp = if isSum
        makeZero(ty)
      else
        makeOne(ty)
      end
    else
      @match [exp, args...] = args
       op = if isSum
        makeAdd(ty)
      else
        makeMul(ty)
      end
      for e in args
        exp = BINARY_EXPRESSION(exp, op, e)
      end
    end
  else
     exp = CALL_EXPRESSION(call)
  end
  return exp
end

function simplifyTranspose(arg::Expression, call::Call)
  local exp::Expression
  local e::Expression
  if hasArrayCall(arg)
    e = arg
  else
    (e, _) = expand(arg)
  end
  exp = begin
    @match e begin
      ARRAY_EXPRESSION(
        __,
      ) where {(ArrayUtil.all(e.elements, isArray))} => transposeArray(e)
      _ => CALL_EXPRESSION(call)
    end
  end
  return exp
end

"""
An array constructor with its iterator ranges simplified; one iterator over a range of 0 or 1
elements gives the empty array or the array of its one element (omc simplifyArrayConstructor).
"""
function simplifyArrayConstructor(call::Call)::Expression
  local iters::List{Tuple{InstNode, Expression}} = list((Util.tuple21(i), simplify(Util.tuple22(i))) for i in call.iters)
  if !listEmpty(iters) && listEmpty(listRest(iters))
    local (iter::InstNode, e::Expression) = listHead(iters)
    local range_ty::ModelicaType = typeOf(e)
    if isvariant(range_ty, TYPE_ARRAY) && listLength(range_ty.dimensions) == 1
      local dim::Dimension = listHead(range_ty.dimensions)
      local dim_size::Int = isKnown(dim) && hasSizeExp(dim) ? size(dim) : -1
      dim_size == 0 && return makeEmptyArray(call.ty)
      if dim_size == 1
        local expanded::Expression = Base.first(expand(e))
        if expanded isa ARRAY_EXPRESSION && length(expanded.elements) == 1
          return simplify(makeArray(call.ty, Expression[replaceIterator(call.exp, iter, expanded.elements[1])]))
        end
      end
    end
  end
  return CALL_EXPRESSION(TYPED_ARRAY_CONSTRUCTOR(call.ty, call.var, simplify(call.exp), iters))
end

#= The argument is not named sizeExp: that is Dimension's size expression, called below. =#
function simplifySize(sizeCall::Expression)
   sizeCall = begin
    local exp::Expression
    local index::Expression
    local dim::Dimension
    local dims::List{Dimension}
    @match sizeCall begin
      SIZE_EXPRESSION(exp, SOME(index)) => begin
        index = simplify(index)
        if isLiteral(index)
          dim = listGet(
            arrayDims(typeOf(exp)),
            toInteger(index),
          )
          if isKnown(dim)
            exp = INTEGER_EXPRESSION(size(dim))
          else
            exp = SIZE_EXPRESSION(exp, SOME(index))
          end
        else
          exp = SIZE_EXPRESSION(exp, SOME(index))
        end
        exp
      end
      SIZE_EXPRESSION(__) => begin
         dims = arrayDims(typeOf(sizeCall.exp))
        if ListUtil.all(dims, d -> isKnown(d, true))
           exp = makeArray(
            TYPE_ARRAY(
              TYPE_INTEGER(),
              list(fromInteger(listLength(dims))),
            ),
            Expression[sizeExp(d) for d in dims],
          )
        else
           exp = sizeCall
        end
        exp
      end
    end
  end
  return sizeCall
end

#= Reuse `orig` when the fallback would rebuild the identical binary (same
   operands by identity, same operator); otherwise allocate a fresh node. =#
@inline function reuseBinary(@nospecialize(orig), @nospecialize(e1), op::OPERATOR, @nospecialize(e2))
  if orig isa BINARY_EXPRESSION && orig.operator === op &&
     referenceEq(orig.exp1, e1) && referenceEq(orig.exp2, e2)
    return orig
  end
  return BINARY_EXPRESSION(e1, op, e2)
end

@nospecializeinfer function simplifyBinary(@nospecialize(binaryExp::Expression))
  local e1::Expression
  local e2::Expression
  local se1::Expression
  local se2::Expression
  local op::OPERATOR
  @match BINARY_EXPRESSION(e1, op, e2) = binaryExp
  se1 = simplify(e1)
  se2 = simplify(e2)
  binaryExp = simplifyBinaryOp(se1, op, se2, binaryExp)
  if Flags.isSet(Flags.NF_EXPAND_OPERATIONS) && !hasArrayCall(binaryExp)
    (binaryExp, _) = expand(binaryExp)
  end
  return binaryExp
end

"""Whether `simplifyBinaryOp` of two array literals goes element by element (as omc: `+`, `-` and the `.op` operators)."""
function _simplifiesElementWise(op::OPERATOR)::Bool
  local o::Int = op.op
  return o == Op.ADD || o == Op.SUB || isElementWise(op)
end

"""
Two array literals combined element by element, each pair simplified (omc's simplifyBinaryEW): `{x, 1} .* {2, y}` is
`{x * 2.0, y}`. The rows of a matrix keep the element-wise operator and are combined the same way; scalars get the
scalar operator (omc leaves the rows as `{x, 1.0} .* {2.0, y}`). Arrays of different lengths stay a binary expression.
"""
function _simplifyBinaryEW(a::ARRAY_EXPRESSION, op::OPERATOR, b::ARRAY_EXPRESSION)::Expression
  length(a.elements) == length(b.elements) || return BINARY_EXPRESSION(a, op, b)
  local eop::OPERATOR = unlift(op)
  isArray(eop.ty) || (eop = stripEW(eop))
  local elems::Vector{Expression} = Vector{Expression}(undef, length(a.elements))
  for i in eachindex(elems)
    elems[i] = simplifyBinaryOp(a.elements[i], eop, b.elements[i])
  end
  return makeArray(typeOf(op), elems)
end

@nospecializeinfer function simplifyBinaryOp(@nospecialize(exp1::Expression), op::OPERATOR, @nospecialize(exp2::Expression), @nospecialize(orig = nothing))
  local outExp::Expression

  if isLiteral(exp1) && isLiteral(exp2)
    outExp = evalBinaryOp(
      expand(exp1)[1],
      op,
      expand(exp2)[1],
    )
    #= Literal operands Ceval cannot combine (a division by zero, mismatched arrays): the operation stays. =#
    outExp = isEvalFailure(outExp) ? BINARY_EXPRESSION(exp1, op, exp2) : stripBindingInfo(outExp)
  elseif exp1 isa ARRAY_EXPRESSION && exp2 isa ARRAY_EXPRESSION && _simplifiesElementWise(op)
    outExp = _simplifyBinaryEW(exp1, op, exp2)
  else
    outExp = begin
      @match op.op begin
        Op.ADD => simplifyBinaryAdd(exp1, op, exp2, orig)

        Op.SUB => simplifyBinarySub(exp1, op, exp2, orig)

        Op.MUL => simplifyBinaryMul(exp1, op, exp2, false, orig)

        Op.DIV => simplifyBinaryDiv(exp1, op, exp2, orig)

        Op.POW => simplifyBinaryPow(exp1, op, exp2, orig)

        _ => reuseBinary(orig, exp1, op, exp2)
      end
    end
  end
  return outExp
end

@nospecializeinfer function simplifyBinaryAdd(@nospecialize(exp1::Expression), op::OPERATOR, @nospecialize(exp2::Expression), @nospecialize(orig = nothing))
  local outExp::Expression

  if isZero(exp1)
    outExp = exp2
  elseif isZero(exp2)
    outExp = exp1
  elseif isNegated(exp2)
    outExp = BINARY_EXPRESSION(
      exp1,
      negate(op),
      negate(exp2),
    )
  else
    outExp = reuseBinary(orig, exp1, op, exp2)
  end
  #= 0 + e = e
     e + 0 = e
     e1 + -(e2) = e1 - e2 =#
  return outExp
end

@nospecializeinfer function simplifyBinarySub(@nospecialize(exp1::Expression), op::OPERATOR, @nospecialize(exp2::Expression), @nospecialize(orig = nothing))
  local outExp::Expression

  if isZero(exp1)
     outExp = UNARY_EXPRESSION(
      makeUMinus(typeOf(op)),
      exp2,
    )
  elseif isZero(exp2)
     outExp = exp1
  elseif isNegated(exp2)
     outExp = BINARY_EXPRESSION(
      exp1,
      negate(op),
      negate(exp2),
    )
  else
     outExp = reuseBinary(orig, exp1, op, exp2)
  end
  #= 0 - e = -e
     e - 0 = e
     e1 - -(e2) = e1 + e2 =#
  return outExp
end

@nospecializeinfer function simplifyBinaryMul(
  @nospecialize(exp1::Expression),
  op::OPERATOR,
  @nospecialize(exp2::Expression),
  switched::Bool = false,
  @nospecialize(orig = nothing),
)
  local outExp::Expression

   outExp = begin
    @match exp1 begin
      INTEGER_EXPRESSION(value = 0) => exp1

      REAL_EXPRESSION(value = 0.0) => exp1

      INTEGER_EXPRESSION(value = 1) => exp2

      REAL_EXPRESSION(value = 1.0) => exp2

      _ => begin
        if switched
          #= operands are swapped back to original order here =#
          reuseBinary(orig, exp2, op, exp1)
        else
          simplifyBinaryMul(exp2, op, exp1, true, orig)
        end
      end
    end
  end
  #= 0 * e = 0
     1 * e = e =#
  return outExp
end

@nospecializeinfer function simplifyBinaryDiv(@nospecialize(exp1::Expression), op::OPERATOR, @nospecialize(exp2::Expression), @nospecialize(orig = nothing))
  local outExp::Expression

  #= e / 1 = e
     0 / e = 0 for a scalar e that is not a literal, as omc's ExpressionSimplify does (MSL 4.1.0
     HeatingNPN_NORGate: Taur = 0 leaves `cbc = 0.0/(NR*vt_t)*exlin2(...)`, a coefficient of der(vbc)
     that is zero but kept the derivative, and the system was structurally singular). =#
  if isOne(exp2)
     outExp = exp1
  elseif isZero(exp1) && !isLiteral(exp2) && isScalar(typeOf(op))
     outExp = makeZero(typeOf(op))
  else
     outExp = reuseBinary(orig, exp1, op, exp2)
  end
  return outExp
end

@nospecializeinfer function simplifyBinaryPow(@nospecialize(exp1::Expression), op::OPERATOR, @nospecialize(exp2::Expression), @nospecialize(orig = nothing))
  local outExp::Expression

  if isZero(exp2)
     outExp = makeOne(typeOf(op))
  elseif isOne(exp2)
     outExp = exp1
  else
     outExp = reuseBinary(orig, exp1, op, exp2)
  end
  return outExp
end

@nospecializeinfer function simplifyUnary(@nospecialize(unaryExp::Expression))
  local e::Expression
  local se::Expression
  local op::OPERATOR
  @match UNARY_EXPRESSION(op, e) = unaryExp
   se = simplify(e)
   unaryExp = simplifyUnaryOp(se, op, unaryExp)
  if Flags.isSet(Flags.NF_EXPAND_OPERATIONS) && !hasArrayCall(unaryExp)
    (unaryExp, _) = expand(unaryExp)
 end
  return unaryExp
end

@nospecializeinfer function simplifyUnaryOp(@nospecialize(exp::Expression), op::OPERATOR, @nospecialize(orig = nothing))
  local outExp::Expression
  if isLiteral(exp)
    outExp = evalUnaryOp(exp, op)
    outExp = isEvalFailure(outExp) ? UNARY_EXPRESSION(op, exp) : stripBindingInfo(outExp)
  elseif orig isa UNARY_EXPRESSION && orig.operator === op && referenceEq(orig.exp, exp)
    outExp = orig
  else
    outExp = UNARY_EXPRESSION(op, exp)
  end
  return outExp
end

@nospecializeinfer function simplifyLogicBinary(@nospecialize(binaryExp::Expression))

  local e1::Expression
  local e2::Expression
  local se1::Expression
  local se2::Expression
  local op::OPERATOR

  @match LBINARY_EXPRESSION(e1, op, e2) = binaryExp
   se1 = simplify(e1)
   se2 = simplify(e2)
   binaryExp = begin
    @match op.op begin
      Op.AND => simplifyLogicBinaryAnd(se1, op, se2, binaryExp)

      Op.OR => simplifyLogicBinaryOr(se1, op, se2, binaryExp)
    end
  end
  return binaryExp
end

#= Reuse `orig` when the LBINARY fallback would rebuild the identical node. =#
@inline function reuseLBinary(@nospecialize(orig), @nospecialize(e1), op::OPERATOR, @nospecialize(e2))
  if orig isa LBINARY_EXPRESSION && orig.operator === op &&
     referenceEq(orig.exp1, e1) && referenceEq(orig.exp2, e2)
    return orig
  end
  return LBINARY_EXPRESSION(e1, op, e2)
end

"""
The elementwise `f(a[i], unlift(op), b[i])` of two arrays (`f` is `simplifyLogicBinaryAnd` or `simplifyLogicBinaryOr`),
an array of the type of `op`. A typed loop: a generator over the abstract elements compiled per element type.
"""
function _logicArrayBinary(f::FT, a::ARRAY_EXPRESSION, op::OPERATOR, b::ARRAY_EXPRESSION)::Expression where {FT<:Function}
  local o::OPERATOR = unlift(op)
  local elems::Vector{Expression} = Vector{Expression}(undef, min(length(a.elements), length(b.elements)))
  for i in eachindex(elems)
    elems[i] = f(a.elements[i], o, b.elements[i])
  end
  return makeArray(typeOf(op), elems)
end

@nospecializeinfer function simplifyLogicBinaryAnd(
  @nospecialize(exp1::Expression),
  op::OPERATOR,
  @nospecialize(exp2::Expression),
  @nospecialize(orig = nothing),
)
  local exp::Expression

   exp = begin
    #= false and e => false =#
    @match (exp1, exp2) begin
      (BOOLEAN_EXPRESSION(false), _) => exp1

      (_, BOOLEAN_EXPRESSION(false)) => exp2

      (BOOLEAN_EXPRESSION(true), _) => exp2

      (_, BOOLEAN_EXPRESSION(true)) => exp1

      (ARRAY_EXPRESSION(__), ARRAY_EXPRESSION(__)) => begin
        _logicArrayBinary(simplifyLogicBinaryAnd, exp1::ARRAY_EXPRESSION, op, exp2::ARRAY_EXPRESSION)
      end

      _ => reuseLBinary(orig, exp1, op, exp2)
    end
  end
  return exp
end

@nospecializeinfer function simplifyLogicBinaryOr(@nospecialize(exp1::Expression), op::OPERATOR, @nospecialize(exp2::Expression), @nospecialize(orig = nothing))
  local exp::Expression

   exp = begin
    #= true or e => true =#
    @match (exp1, exp2) begin
      (BOOLEAN_EXPRESSION(true), _) => exp1

      (_, BOOLEAN_EXPRESSION(true)) => exp2

      (BOOLEAN_EXPRESSION(false), _) => exp2

      (_, BOOLEAN_EXPRESSION(false)) => exp1

      (ARRAY_EXPRESSION(__), ARRAY_EXPRESSION(__)) => begin
        _logicArrayBinary(simplifyLogicBinaryOr, exp1::ARRAY_EXPRESSION, op, exp2::ARRAY_EXPRESSION)
      end

      _ => reuseLBinary(orig, exp1, op, exp2)
    end
  end
  return exp
end

@nospecializeinfer function simplifyLogicUnary(@nospecialize(unaryExp::Expression))
  local e::Expression
  local se::Expression
  local op::OPERATOR
  @match LUNARY_EXPRESSION(op, e) = unaryExp
  se = simplify(e)
  if isLiteral(se)
    unaryExp = evalLogicUnaryOp(se, op)
    unaryExp = stripBindingInfo(unaryExp)
  elseif !referenceEq(e, se)
    unaryExp = LUNARY_EXPRESSION(op, se)
  end
  return unaryExp
end

@nospecializeinfer function simplifyRelation(@nospecialize(relationExp::Expression))
  local e1::Expression
  local e2::Expression
  local se1::Expression
  local se2::Expression
  local op::OPERATOR

  @match RELATION_EXPRESSION(e1, op, e2) = relationExp
   se1 = simplify(e1)
   se2 = simplify(e2)
  if isLiteral(se1) && isLiteral(se2)
     relationExp = evalRelationOp(se1, op, se2)
     relationExp = isEvalFailure(relationExp) ? RELATION_EXPRESSION(se1, op, se2) : stripBindingInfo(relationExp)
  elseif !(referenceEq(e1, se1) && referenceEq(e2, se2))
     relationExp = RELATION_EXPRESSION(se1, op, se2)
  end
  return relationExp
end

@nospecializeinfer function simplifyIf(@nospecialize(ifExp::Expression))

  local cond::Expression
  local tb::Expression
  local fb::Expression

  local ocond::Expression
  local otb::Expression
  local ofb::Expression
  @match IF_EXPRESSION(ocond, otb, ofb) = ifExp
   cond = simplify(ocond)
   ifExp = begin
    @match cond begin
      BOOLEAN_EXPRESSION(__) => begin
        simplify(if cond.value
          otb
        else
          ofb
        end)
      end
      _ => begin
         tb = simplify(otb)
         fb = simplify(ofb)
        if isEqual(tb, fb)
          tb
        elseif referenceEq(cond, ocond) && referenceEq(tb, otb) && referenceEq(fb, ofb)
          ifExp
        else
          IF_EXPRESSION(cond, tb, fb)
        end
      end
    end
  end
  return ifExp
end

@nospecializeinfer function simplifyCast(@nospecialize(exp::Expression), ty::ModelicaType)
  local castExp::Expression
  castExp = begin
    local ety::ModelicaType
    @match (ty, exp) begin
      (TYPE_REAL(__), INTEGER_EXPRESSION(__)) => REAL_EXPRESSION(intReal(exp.value))
      (TYPE_ARRAY(elementType = TYPE_REAL(__)), ARRAY_EXPRESSION(__)) =>
        begin
          ety = unliftArray(ty)
          expElements = Expression[simplifyCast(e, ety) for e in exp.elements]
          expTy = setArrayElementType(exp.ty, arrayElementType(ty))
          ARRAY_EXPRESSION(expTy, expElements, exp.literal)
        end
      _ => CAST_EXPRESSION(ty, exp)
    end
  end
  return castExp
end

@nospecializeinfer function simplifySubscriptedExp(@nospecialize(subscriptedExp::Expression); split = false)
  local e::Expression
  local subs::List{Subscript}
  @match SUBSCRIPTED_EXP_EXPRESSION(e, subs, ty) = subscriptedExp
  subscriptedExp = simplify(e)
  subs = simplifyList(subs, arrayDims(typeOf(e)))
  cond = ! listEmpty(subs) && isArray(subscriptedExp) && ! isEmptyArray(subscriptedExp) &&
    ArrayUtil.allEqual(arrayElements(subscriptedExp), isEqual)
  #= only for a scalar result, as omc: a slice of equal elements stays an array =#
  if !split && !(ListUtil.all(subs, isLiteral)) && isScalar(ty)
    while cond
      @match h <| subs = subs
      subscriptedExp = arrayGet(arrayElements(subscriptedExp), 1)
      cond = ! listEmpty(subs) && isArray(subscriptedExp) && ! isEmptyArray(subscriptedExp) &&
        ArrayUtil.allEqual(arrayElements(subscriptedExp), isEqual)
    end
    if listEmpty(subs)
      return subscriptedExp
    end
  end
  subscriptedExp = applySubscripts(subs, subscriptedExp)
  return subscriptedExp
end

@nospecializeinfer function simplifyTupleElement(@nospecialize(tupleExp::Expression))
  local e::Expression
  local index::Int
  local ty::ModelicaType
  @match TUPLE_ELEMENT_EXPRESSION(e, index, ty) = tupleExp
  e = simplify(e)
  tupleExp = tupleElement(e, ty, index)
  return tupleExp
end

function simplifyRecord(recordExpr::RECORD_EXPRESSION)
  # local args = if Flags.isSet(Flags.NF_EXPAND_FUNC_ARGS)
  #   Expression[if hasArrayCall(arg)
  #                arg
  #              else
  #                Base.first(expand(arg))
  #              end for arg in recordExpr.elements]

  # else
  #   recordExpr.elements
  # end
  # #= TODO, possible use apply here. =#
  # recordExpr.elements = Expression[simplify(e) for e in args]
  return recordExpr
end
