defmodule TestPolicyDomain do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  authorization do
    authorize(:by_default)
  end

  resources do
    resource(TestPolicyDocument)
    resource(TestPolicyEmployee)
    resource(TestPolicyTeam)
  end
end
