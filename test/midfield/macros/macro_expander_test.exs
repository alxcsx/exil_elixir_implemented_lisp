defmodule Midfield.Macros.MacroExpanderTest do
  use ExUnit.Case

  import Midfield.Macros.TestHelpers, only: [id: 1, int: 1, lst: 1, tup: 1, map_node: 1]

  alias Core.{AST, Env}
  alias Midfield.Macros.MacroExpander

  describe "Macro invocation" do
    test "a macro body can return one of its arguments directly" do
      env = Env.new()

      # (def-macro identity (x) x)
      macro_def = %{name: :identity, args: [id(:x)], rest: nil, body: [id(:x)]}

      env = Env.put_macro(env, :identity, macro_def)

      # (identity 42)
      call_ast = lst([id(:identity), int(42)])
      assert {%AST.Literal{type: :Int, value: 42}, _new_env} = MacroExpander.expand(call_ast, env)
    end

    test "expands macro calls inside tuples and maps" do
      env = Env.new()

      macro =
        lst([
          id(:"def-macro"),
          id(:inc),
          tup([id(:x)]),
          lst([id(:quote), lst([id(:+), lst([id(:unquote), id(:x)]), int(1)])])
        ])

      {nil, env} = MacroExpander.expand(macro, env)

      # [ (inc 1) 2 ]
      tuple_ast = tup([lst([id(:inc), int(1)]), int(2)])

      assert {%AST.Tuple{elements: [expanded_inc, %AST.Literal{value: 2}]}, _env} =
               MacroExpander.expand(tuple_ast, env)

      assert expanded_inc == lst([id(:+), int(1), int(1)])

      # {:k (inc 5)}
      map_ast = map_node([{id(:k), lst([id(:inc), int(5)])}])

      assert {%AST.Map{pairs: [{%AST.Identifier{name: :k}, expanded_val}]}, _env} =
               MacroExpander.expand(map_ast, env)

      assert expanded_val == lst([id(:+), int(5), int(1)])
    end

    test "prevents infinite macro expansion with recursion limit" do
      env = Env.new()

      loop_macro =
        lst([
          id(:"def-macro"),
          id(:loop_forever),
          tup([]),
          lst([id(:quote), lst([id(:loop_forever)])])
        ])

      {nil, env} = MacroExpander.expand(loop_macro, env)

      assert_raise RuntimeError, ~r/limite de expansão de macro excedido/, fn ->
        MacroExpander.expand(lst([id(:loop_forever)]), env)
      end
    end

    test "rejects malformed def-macro forms" do
      env = Env.new()

      assert_raise RuntimeError, ~r/sintaxe inválida para def-macro/, fn ->
        MacroExpander.expand(lst([id(:"def-macro")]), env)
      end

      assert_raise RuntimeError, ~r/sintaxe inválida para def-macro/, fn ->
        MacroExpander.expand(lst([id(:"def-macro"), int(123), tup([id(:x)]), id(:x)]), env)
      end
    end

    test "rejects unquote with invalid arity in macro template" do
      env = Env.new()

      bad_unquote_macro =
        lst([
          id(:"def-macro"),
          id(:bad),
          tup([]),
          lst([id(:quote), lst([id(:foo), lst([id(:unquote)])])])
        ])

      {nil, env} = MacroExpander.expand(bad_unquote_macro, env)

      assert_raise RuntimeError, ~r/unquote deve receber exatamente um parâmetro/, fn ->
        MacroExpander.expand(lst([id(:bad)]), env)
      end
    end

    test "macroexpand_1 expands only top level once" do
      env = Env.new()

      inner_macro =
        lst([
          id(:"def-macro"),
          id(:inner),
          tup([id(:x)]),
          lst([id(:quote), lst([id(:+), lst([id(:unquote), id(:x)]), int(1)])])
        ])

      outer_macro =
        lst([
          id(:"def-macro"),
          id(:outer),
          tup([id(:x)]),
          lst([id(:quote), lst([id(:inner), lst([id(:unquote), id(:x)])])])
        ])

      {nil, env} = MacroExpander.expand(inner_macro, env)
      {nil, env} = MacroExpander.expand(outer_macro, env)

      call = lst([id(:outer), int(10)])

      # macroexpand_1 produces (inner 10)
      assert %AST.List{elements: [%AST.Identifier{name: :inner}, %AST.Literal{value: 10}]} =
               MacroExpander.macroexpand_1(call, env)

      # macroexpand produces (+ 10 1)
      assert %AST.List{
               elements: [
                 %AST.Identifier{name: :+},
                 %AST.Literal{value: 10},
                 %AST.Literal{value: 1}
               ]
             } = MacroExpander.macroexpand(call, env)
    end

    test "MacroExpander.run returns {:error, reason} on failure" do
      env = Env.new()
      bad_module = %AST.Module{name: :main, body: [lst([id(:unquote), id(:x)])]}

      assert {:error, msg} = MacroExpander.run(bad_module, env)
      assert msg =~ "unquote só pode"
    end

    test "quasiquote expands unquote and unquote-splicing inside tuples" do
      env = Env.new()

      # (def-macro wrap-tup [x items] (quote [(unquote x) (unquote-splicing items)]))
      macro =
        lst([
          id(:"def-macro"),
          id(:wrap_tup),
          tup([id(:x), id(:items)]),
          lst([
            id(:quote),
            tup([
              lst([id(:unquote), id(:x)]),
              lst([id(:"unquote-splicing"), id(:items)])
            ])
          ])
        ])

      {nil, env} = MacroExpander.expand(macro, env)

      call = lst([id(:wrap_tup), int(42), tup([int(1), int(2)])])

      assert {%AST.Tuple{
                elements: [
                  %AST.Literal{value: 42},
                  %AST.Literal{value: 1},
                  %AST.Literal{value: 2}
                ]
              }, _} = MacroExpander.expand(call, env)
    end

    test "quasiquote expands unquote inside maps" do
      env = Env.new()

      # (def-macro wrap-map [val] (quote {:result (unquote val)}))
      macro =
        lst([
          id(:"def-macro"),
          id(:wrap_map),
          tup([id(:val)]),
          lst([
            id(:quote),
            map_node([
              {%AST.Literal{type: :Key, value: :result}, lst([id(:unquote), id(:val)])}
            ])
          ])
        ])

      {nil, env} = MacroExpander.expand(macro, env)

      call = lst([id(:wrap_map), int(99)])

      assert {%AST.Map{
                pairs: [
                  {%AST.Literal{type: :Key, value: :result}, %AST.Literal{value: 99}}
                ]
              }, _} = MacroExpander.expand(call, env)
    end

    test "variadic macro with 0 extra arguments binds empty list to rest" do
      env = Env.new()

      # (def-macro var-m [head | tail] (quote [(unquote head) (unquote tail)]))
      macro =
        lst([
          id(:"def-macro"),
          id(:var_m),
          tup([id(:head), id(:|), id(:tail)]),
          lst([
            id(:quote),
            tup([lst([id(:unquote), id(:head)]), lst([id(:unquote), id(:tail)])])
          ])
        ])

      {nil, env} = MacroExpander.expand(macro, env)

      # Called with just 1 arg -> rest should be empty list/tuple
      call = lst([id(:var_m), int(10)])

      assert {%AST.Tuple{
                elements: [
                  %AST.Literal{value: 10},
                  %AST.List{elements: []}
                ]
              }, _} = MacroExpander.expand(call, env)
    end

    test "macro arity error raises RuntimeError" do
      env = Env.new()

      # (def-macro fixed [a b] (quote (+ (unquote a) (unquote b))))
      macro =
        lst([
          id(:"def-macro"),
          id(:fixed),
          tup([id(:a), id(:b)]),
          lst([
            id(:quote),
            lst([id(:+), lst([id(:unquote), id(:a)]), lst([id(:unquote), id(:b)])])
          ])
        ])

      {nil, env} = MacroExpander.expand(macro, env)

      assert_raise RuntimeError, ~r/Macro fixed expected 2 arguments, got 1/, fn ->
        MacroExpander.expand(lst([id(:fixed), int(1)]), env)
      end
    end
  end
end
