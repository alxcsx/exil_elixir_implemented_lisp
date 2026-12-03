defmodule Midfield.Constants.SourceFiles do
  @moduledoc """
  **Que extensões distingue?** `.exl` para módulos e `.exls` para scripts.

  **O que mais fornece?** O marcador `.exil`, o padrão de nomes de arquivo e o caminho do Prelude.
  """

  @stdlib_dir Path.expand("../../stdlib", __DIR__)
  @extension ".exl"
  @script_extension ".exls"
  @root_marker ".exil"
  @segment ~r/^[a-z][a-z0-9]*([_-][a-z0-9]+)*$/
  @prelude_file Path.join(@stdlib_dir, "prelude.exl")

  def stdlib_dir, do: @stdlib_dir
  def extension, do: @extension
  def script_extension, do: @script_extension
  def root_marker, do: @root_marker
  def segment, do: @segment
  def prelude_file, do: @prelude_file
end
