defmodule TestPolicyEmployee do
  @moduledoc false
  # Everyone can read employees, but only an admin their salary, bonus, address and
  # (private) notes
  use Ash.Resource,
    domain: TestPolicyDomain,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  ets do
    private?(true)
  end

  attributes do
    uuid_primary_key(:id)
    attribute(:name, :string, public?: true)
    attribute(:grade, :string, public?: true)
    attribute(:salary, :string, public?: true)
    attribute(:address, TestPolicyAddress, public?: true)
    attribute(:badge, :string)
    attribute(:notes, :string)
  end

  relationships do
    belongs_to(:team, TestPolicyTeam, public?: true, attribute_public?: true)
  end

  calculations do
    calculate(:pay_band, :string, expr(salary), public?: true)
    calculate(:bonus, :string, expr(salary), public?: true)
  end

  aggregates do
    first(:team_code, :team, :code, public?: true)
  end

  actions do
    defaults([:read, create: [:name, :grade, :salary, :address, :badge, :notes, :team_id]])

    read :by_keyset do
      pagination(keyset?: true, required?: false)
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if(always())
    end
  end

  field_policies do
    private_fields(:include)

    field_policy [:salary, :address, :notes, :bonus] do
      authorize_if(actor_attribute_equals(:admin, true))
    end

    field_policy [:name, :grade, :badge, :team_id, :pay_band, :team_code] do
      authorize_if(always())
    end
  end
end
