defmodule TestPolicyTeam do
  @moduledoc false
  # Only some users can read teams. It has no field policies, so anything hidden here is
  # hidden by the read policy alone.
  use Ash.Resource,
    domain: TestPolicyDomain,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  ets do
    private?(true)
  end

  attributes do
    uuid_primary_key(:id)
    attribute(:code, :string, public?: true)
    attribute(:nickname, :string)
  end

  actions do
    defaults([:read, create: [:code, :nickname]])
  end

  policies do
    policy action_type(:read) do
      authorize_if(expr(^actor(:reads_teams) == true))
    end
  end
end
