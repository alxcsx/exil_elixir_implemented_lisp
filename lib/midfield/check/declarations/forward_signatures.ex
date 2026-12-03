defmodule Midfield.Check.Declarations.ForwardSignatures do
  @moduledoc """
  **Por que varre as formas primeiro?** Para conferir usos de funções declaradas depois do ponto em que seus nomes aparecem.

  **Que informação preserva?** A assinatura elegível da primeira definição futura que fornece o nome.
  """

  alias Core.AST.{Identifier, List}
  alias Core.Env
  alias Midfield.Check.Annotations.SignatureParser
  alias Midfield.Check.TypeChecker

  def collect_forward_signatures(forms, env) do
    {signatures, _} =
      Enum.reduce(forms, {%{}, env}, fn
        %List{elements: [%Identifier{module: nil, name: name} | _]} = form, {sigs, current}
        when name in [:spec, :"def-type"] ->
          case prepare_declaration(form, current) do
            {:ok, _, next} -> {sigs, next}
            _ -> {sigs, current}
          end

        %List{
          elements: [
            %Identifier{module: nil, name: :def},
            %Identifier{module: nil, name: name},
            value
          ]
        },
        {sigs, current} ->
          sigs =
            if not Map.has_key?(sigs, name) and
                 match?(%List{elements: [%Identifier{module: nil, name: :fn} | _]}, value) do
              signature = Env.get_module_type(current, {:spec, name})

              if signature != nil and
                   Enum.all?(
                     SignatureParser.spec_members(signature),
                     &is_integer(SignatureParser.spec_arity(&1))
                   ) do
                Map.put(sigs, name, signature)
              else
                sigs
              end
            else
              sigs
            end

          {sigs, Env.delete_type(current, {:spec, name})}

        _, acc ->
          acc
      end)

    %{env | forward_signatures: signatures}
  end

  def prepare_declaration(
        %List{elements: [%Identifier{module: nil, name: :spec} | _]} = form,
        env
      ) do
    with {:ok, name, type} <- SignatureParser.read_spec(form, env) do
      {:ok, nil, Env.put_type(env, {:spec, name}, type)}
    end
  end

  def prepare_declaration(%List{elements: [%Identifier{module: nil, name: name} | _]} = form, env)
      when name in [:"def-type", :def],
      do: TypeChecker.run(form, env)

  def prepare_declaration(_form, env), do: {:ok, nil, env}
end
