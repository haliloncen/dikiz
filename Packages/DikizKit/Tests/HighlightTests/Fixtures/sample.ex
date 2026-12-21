defmodule Demo do
  @moduledoc "Synthetic"

  def hello(name \\ "world") do
    case name do
      "" -> :error
      n -> {:ok, "Hello #{n}"}
    end
  end
end
