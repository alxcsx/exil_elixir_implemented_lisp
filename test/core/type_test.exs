defmodule Core.TypeTest do
  use ExUnit.Case, async: true

  test "união preserva representante de tipos equivalentes" do
    intersection = {:Intersection, [{:Map, %{a: :Int}}, {:Map, %{b: :Str}}]}
    map = {:Map, %{a: :Int, b: :Str}}

    for types <- [[intersection, map], [map, intersection]] do
      result = Core.Type.union(types)
      refute result == :Never
      assert Core.Type.subtype?(intersection, result)
      assert Core.Type.subtype?(map, result)
    end
  end

  test "interseção de funções cobre domínio numérico" do
    num = {:Union, [:Int, :Float]}
    overload = {:Intersection, [{:Fn, [:Int], :Int}, {:Fn, [:Float], :Float}]}
    assert Core.Type.subtype?(overload, {:Fn, [num], num})
    assert Core.Type.format({:Fn, [num], :Int}) == "(-> [(U Int Float)] Int)"
  end

  alias Core.Type

  test "Never e operações de junção e encontro" do
    assert Type.subtype?(:Never, :Int)
    assert Type.union([]) == :Never
    assert Type.union([:Never, :Int]) == :Int
    assert Type.meet(:Int, :Float) == :Never

    assert Type.join({:Fn, [:Int], :Int}, {:Fn, [:Float], :Float}) ==
             {:Fn, [:Never], {:Union, [:Int, :Float]}}
  end

  test "interseção de funções cobre o domínio unário" do
    overload = {:Intersection, [{:Fn, [:Int], :Int}, {:Fn, [:Float], :Float}]}
    assert Type.subtype?(overload, {:Fn, [{:Union, [:Int, :Float]}], {:Union, [:Int, :Float]}})
    refute Type.subtype?(overload, {:Fn, [{:Union, [:Int, :Str]}], :Unknown})
    refute Type.subtype?(overload, {:Fn, [{:Union, [:Int, :Float]}], :Int})
  end

  test "refinamento e diferença conservam alternativas parciais" do
    assert Type.refine({:Union, [:Int, :Str]}, :Int) == :Int
    assert Type.subtract({:Union, [:Int, :Str]}, :Int) == :Str
    assert Type.subtract(:Unknown, :Int) == :Unknown
    assert Type.testable({:Fn, [:Int], :Str}) == {:ok, {:Fn, [:Never], :Unknown}}
  end

  describe "primitive_types/0" do
    test "retorna os tipos primitivos canônicos" do
      primitives = Type.primitive_types()
      assert :Unknown in primitives
      assert :Int in primitives
      assert :Float in primitives
      assert :Str in primitives
      assert :Symbol in primitives
      assert :List in primitives
      assert :Tuple in primitives
      assert :Map in primitives
    end
  end

  describe "subtype?/2" do
    test "regras com Unknown" do
      refute Type.subtype?(:Unknown, :Int)
      assert Type.subtype?(:Int, :Unknown)
      assert Type.subtype?(:Unknown, :Unknown)
      assert Type.subtype?({:Map, %{a: :Int}}, :Unknown)
    end

    test "regras primitivas e reflexividade" do
      assert Type.subtype?(:Int, :Int)
      assert Type.subtype?(:Float, :Float)
      assert Type.subtype?(:Str, :Str)
      assert Type.subtype?(:Symbol, :Symbol)
      refute Type.subtype?(:Int, :Str)
      refute Type.subtype?(:Str, :Int)
    end

    test "subtipagem de símbolos" do
      assert Type.subtype?({:Symbol, :ok}, {:Symbol, :ok})
      assert Type.subtype?({:Symbol, :ok}, :Symbol)
      refute Type.subtype?({:Symbol, :ok}, {:Symbol, :error})
      refute Type.subtype?(:Symbol, {:Symbol, :ok})
    end

    test "subtipagem de tuplas" do
      assert Type.subtype?({:Tuple, [:Int, :Str]}, {:Tuple, [:Int, :Str]})
      assert Type.subtype?({:Tuple, [:Int, :Str]}, {:Tuple, [:Unknown, :Unknown]})
      assert Type.subtype?({:Tuple, [:Int, :Str]}, :Tuple)
      refute Type.subtype?({:Tuple, [:Int, :Str]}, {:Tuple, [:Int]})
      refute Type.subtype?({:Tuple, [:Int]}, {:Tuple, [:Int, :Str]})
      refute Type.subtype?({:Tuple, [:Str]}, {:Tuple, [:Int]})
    end

    test "subtipagem de listas" do
      assert Type.subtype?({:List, :Int}, {:List, :Int})
      assert Type.subtype?({:List, :Int}, {:List, :Unknown})
      assert Type.subtype?({:List, :Int}, :List)
      refute Type.subtype?({:List, :Int}, {:List, :Str})
    end

    test "subtipagem estrutural de mapas (largura e profundidade)" do
      # Largura: subtipo pode ter mais campos
      assert Type.subtype?({:Map, %{a: :Int, b: :Str}}, {:Map, %{a: :Int}})
      refute Type.subtype?({:Map, %{a: :Int}}, {:Map, %{a: :Int, b: :Str}})
      assert Type.subtype?({:Map, %{a: :Int}}, :Map)

      # Profundidade: campos aninhados são subtipos
      nested_actual = {:Map, %{coords: {:Map, %{x: :Int, y: :Int, z: :Int}}}}
      nested_expected = {:Map, %{coords: {:Map, %{x: :Int, y: :Int}}}}
      assert Type.subtype?(nested_actual, nested_expected)
    end

    test "subtipagem de funções (contravariância nos parâmetros, covariância no retorno)" do
      num = {:Union, [:Int, :Float]}
      # fn_sub aceita qualquer Num e retorna Int
      fn_sub = {:Fn, [num], :Int}
      # fn_super aceita apenas Int e pode retornar qualquer Num
      fn_super = {:Fn, [:Int], num}

      assert Type.subtype?(fn_sub, fn_super)
      refute Type.subtype?(fn_super, fn_sub)

      assert Type.subtype?({:Fn, [:Int], :Int}, :Fn)
    end

    test "subtipagem com Uniões" do
      num_union = {:Union, [:Int, :Float]}
      assert Type.subtype?(:Int, num_union)
      assert Type.subtype?(:Float, num_union)
      refute Type.subtype?(:Str, num_union)

      # Subtipo é união: todas as alternativas devem ser subtipos
      assert Type.subtype?({:Union, [:Int, :Int]}, :Int)
      refute Type.subtype?({:Union, [:Int, :Str]}, :Int)
    end

    test "subtipagem com Interseções" do
      inter = {:Intersection, [{:Map, %{a: :Int}}, {:Map, %{b: :Str}}]}
      assert Type.subtype?(inter, {:Map, %{a: :Int}})
      assert Type.subtype?(inter, {:Map, %{b: :Str}})
      assert Type.subtype?(inter, {:Map, %{a: :Int, b: :Str}})
      # Disjoint primitive intersection is subtype of both members
      inter_prim = {:Intersection, [:Int, :Str]}
      assert Type.subtype?(inter_prim, :Int)
      assert Type.subtype?(inter_prim, :Str)
    end

    test "resolve e extruda variáveis dentro do corpo recursivo" do
      alias Core.Infer

      {:infer, inner_id} = inner = Infer.fresh(2)
      outside = Infer.fresh(1)
      key = {:Box, 0}
      body = {:Tuple, [inner, {:Self, key}]}
      box = {:Rec, {:Box, 0, [inner]}, body}

      assert :ok = Infer.constrain(:Int, inner)
      assert :ok = Infer.constrain(inner, :Int)
      resolved = {:Rec, {:Box, 0, [:Int]}, {:Tuple, [:Int, {:Self, key}]}}
      assert Infer.coalesce(box) == resolved
      assert Infer.coalesce(box, :negative) == resolved

      assert :ok = Infer.constrain(box, outside)
      refute Map.has_key?(Infer.generalize(outside).nodes, inner_id)
    end

    test "subtipagem e inferência com tipos recursivos" do
      k1 = {:IntList, 1}
      int_list = {:Rec, k1, {:Union, [{:Symbol, nil}, {:Tuple, [:Int, {:Self, k1}]}]}}

      k2 = {:NumList, 2}

      num_list =
        {:Rec, k2, {:Union, [{:Symbol, nil}, {:Tuple, [{:Union, [:Int, :Float]}, {:Self, k2}]}]}}

      k3 = {:StrList, 3}
      str_list = {:Rec, k3, {:Union, [{:Symbol, nil}, {:Tuple, [:Str, {:Self, k3}]}]}}

      k4 = {:UnfoldedIntList, 4}

      equiv_int_list =
        {:Rec, k4,
         {:Union,
          [
            {:Symbol, nil},
            {:Tuple, [:Int, {:Union, [{:Symbol, nil}, {:Tuple, [:Int, {:Self, k4}]}]}]}
          ]}}

      kt = {:Tree, 5}

      tree =
        {:Rec, kt,
         {:Union,
          [{:Symbol, :leaf}, {:Map, %{value: :Int, left: {:Self, kt}, right: {:Self, kt}}}]}}

      assert Type.subtype?({:Symbol, nil}, int_list)
      assert Type.subtype?({:Tuple, [:Int, {:Symbol, nil}]}, int_list)
      assert Type.subtype?(int_list, num_list)
      assert Type.subtype?(int_list, equiv_int_list)
      assert Type.subtype?(equiv_int_list, int_list)
      assert Type.subtype?(tree, tree)
      assert Type.subtype?({:Symbol, :leaf}, tree)
      refute Type.subtype?(int_list, str_list)
      refute Type.subtype?(num_list, int_list)

      assert :ok = Core.Infer.constrain(int_list, equiv_int_list)
      assert :ok = Core.Infer.constrain(int_list, num_list)
      assert {:error, _} = Core.Infer.constrain(int_list, str_list)
      assert Core.Infer.coalesce(int_list) == int_list

      assert {:ok, ^int_list} = Type.testable(int_list)
      assert {:ok, {:Union, [:Int, :Str]}} = Type.testable({:Union, [:Int, :Str]})
      assert :error = Type.testable({:Union, [:Int, :Unknown]})
      assert Type.refine(int_list, {:Symbol, nil}) == {:Symbol, nil}
      assert Type.subtract(int_list, {:Symbol, nil}) == {:Tuple, [:Int, int_list]}
      assert Type.join({:Symbol, nil}, int_list) == int_list
    end
  end

  describe "substitute/2" do
    test "substitui variáveis de tipo em estruturas aninhadas" do
      type = {:Map, %{val: {:type_var, :T}, items: {:List, {:type_var, :T}}}}
      substitutions = %{T: :Int}

      assert Type.substitute(type, substitutions) ==
               {:Map, %{val: :Int, items: {:List, :Int}}}
    end

    test "substitui em funções e uniões" do
      type = {:Fn, [{:type_var, :A}], {:Union, [{:type_var, :B}, :Str]}}
      substitutions = %{A: :Int, B: :Float}

      assert Type.substitute(type, substitutions) ==
               {:Fn, [:Int], {:Union, [:Float, :Str]}}
    end
  end

  describe "of_value/1 reflexão de tipos em tempo de execução" do
    test "primitivos" do
      assert Type.of_value(42) == :Int
      assert Type.of_value(3.14) == :Float
      assert Type.of_value("texto") == :Str
      assert Type.of_value(:status) == {:Symbol, :status}
      assert Type.of_value(true) == {:Symbol, true}
    end

    test "tuplas" do
      assert Type.of_value({1, "a", :ok}) == {:Tuple, [:Int, :Str, {:Symbol, :ok}]}
    end

    test "listas homogêneas e heterogêneas" do
      assert Type.of_value([]) == {:List, :Unknown}
      assert Type.of_value([1, 2, 3]) == {:List, :Int}
      assert Type.of_value([1, "a"]) == {:List, {:Union, [:Int, :Str]}}
    end

    test "mapas" do
      assert Type.of_value(%{name: "Alice", age: 30}) ==
               {:Map, %{name: :Str, age: :Int}}
    end

    defmodule TestStruct do
      defstruct [:id, :active]
    end

    test "structs Elixir são refletidas como mapas tipados" do
      struct_val = %TestStruct{id: 1, active: true}
      assert Type.of_value(struct_val) == {:Map, %{id: :Int, active: {:Symbol, true}}}
    end

    test "funções" do
      assert Type.of_value(fn x -> x end) == {:Fn, [:Unknown], :Unknown}
      assert Type.of_value(fn a, b -> a + b end) == {:Fn, [:Unknown, :Unknown], :Unknown}
    end
  end
end
