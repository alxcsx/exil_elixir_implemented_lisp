defmodule Midfield.Macros.ExpanderTest do
  use ExUnit.Case

  import Midfield.Macros.TestHelpers, only: [id: 1, int: 1, lst: 1, tup: 1]

  alias Core.{AST, Env}
  alias Midfield.Macros.MacroExpander

  describe "AST Expansion" do
    test "keeps non-macro calls as raw lists" do
      env = Env.new()
      # (+ 1 2)
      ast = lst([id(:+), int(1), int(2)])

      assert {%AST.List{
                elements: [
                  %AST.Identifier{name: :+},
                  %AST.Literal{type: :Int, value: 1},
                  %AST.Literal{type: :Int, value: 2}
                ]
              }, _new_env} =
               MacroExpander.expand(ast, env)
    end

    test "def-macro stores definition in Env" do
      env = Env.new()

      # (def-macro identity [x] x)
      macro_ast =
        lst([
          id(:"def-macro"),
          id(:identity),
          tup([id(:x)]),
          id(:x)
        ])

      assert {nil, new_env} = MacroExpander.expand(macro_ast, env)
      assert Env.has_macro?(new_env, :identity)

      macro_def = Env.get_macro(new_env, :identity)
      assert macro_def.name == :identity
      assert macro_def.args == [id(:x)]

      # Pruning check
      assert {[], _env} = MacroExpander.expand_list([macro_ast], env)
    end

    test "def-macro is removed from the AST after evaluated" do
      env = Env.new()

      # (def-macro identity (x) x)
      macro_ast =
        lst([
          id(:"def-macro"),
          id(:identity),
          tup([id(:x)]),
          lst([id(:x)])
        ])

      assert {[], _env} = MacroExpander.expand_list([macro_ast], env)
    end

    test "quote compiles its template into AST constructors without evaluating inner nodes" do
      env = Env.new()
      # (quote (+ 1 2))
      ast = lst([id(:quote), lst([id(:+), int(1), int(2)])])

      assert {%AST.List{
                elements: [%AST.List{elements: [%AST.Identifier{name: :_unsafe_ffi} | _]} | _]
              }, _env} =
               MacroExpander.expand(ast, env)
    end

    test "template macros splice their raw AST arguments" do
      env = Env.new()

      macro =
        lst([
          id(:"def-macro"),
          id(:unless),
          tup([id(:condition), id(:body)]),
          lst([
            id(:quote),
            lst([
              id(:if),
              lst([id(:unquote), id(:condition)]),
              lst([id(:quote), id(nil)]),
              lst([id(:unquote), id(:body)])
            ])
          ])
        ])

      {nil, env} = MacroExpander.expand(macro, env)

      assert {%AST.List{elements: [if_node, condition, _nil, body]}, _env} =
               MacroExpander.expand(lst([id(:unless), id(:ready), lst([id(:work)])]), env)

      assert if_node == id(:if)
      assert condition == id(:ready)
      assert body == lst([id(:work)])
    end

    test "an unquote outside a macro template is invalid" do
      assert_raise RuntimeError, ~r/unquote só pode/, fn ->
        MacroExpander.expand(lst([id(:unquote), id(:value)]), Env.new())
      end
    end

    test "template macros splice tuple elements into a quoted list" do
      macro =
        lst([
          id(:"def-macro"),
          id(:begin),
          tup([id(:forms)]),
          lst([
            id(:quote),
            lst([
              id(:let),
              tup([]),
              lst([id(:"unquote-splicing"), id(:forms)])
            ])
          ])
        ])

      {nil, env} = MacroExpander.expand(macro, Env.new())

      assert {%AST.List{elements: [let, %AST.Tuple{elements: []}, first, second]}, _env} =
               MacroExpander.expand(
                 lst([id(:begin), tup([lst([id(:first)]), lst([id(:second)])])]),
                 env
               )

      assert let == id(:let)
      assert first == lst([id(:first)])
      assert second == lst([id(:second)])
    end

    test "macro rest parameters bind the remaining raw AST arguments" do
      macro =
        lst([
          id(:"def-macro"),
          id(:begin),
          tup([id(:first), id(:|), id(:rest)]),
          lst([
            id(:quote),
            lst([
              id(:let),
              tup([]),
              lst([id(:unquote), id(:first)]),
              lst([id(:"unquote-splicing"), id(:rest)])
            ])
          ])
        ])

      {nil, env} = MacroExpander.expand(macro, Env.new())

      assert {%AST.List{elements: [_, _, first, second, third]}, _env} =
               MacroExpander.expand(
                 lst([id(:begin), lst([id(:first)]), lst([id(:second)]), lst([id(:third)])]),
                 env
               )

      assert first == lst([id(:first)])
      assert second == lst([id(:second)])
      assert third == lst([id(:third)])
    end

    test "unquote-splicing outside a macro template is invalid" do
      assert_raise RuntimeError, ~r/unquote-splicing só pode/, fn ->
        MacroExpander.expand(lst([id(:"unquote-splicing"), id(:forms)]), Env.new())
      end
    end

    test "import is pruned and registered in Env" do
      env = Env.new()

      assert {nil, env} = MacroExpander.expand(lst([id(:import), id(:foo)]), env)
      assert env.imports == [:foo]

      assert {nil, env} =
               MacroExpander.expand(lst([id(:import), id(:bar), id(:as), id(:b)]), env)

      assert env.aliases[:b] == :bar
      assert env.imports == [:foo]
    end
  end
end
