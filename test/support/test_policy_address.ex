defmodule TestPolicyAddress do
  @moduledoc false
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute(:city, :string, public?: true)
  end
end
