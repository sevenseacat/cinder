defmodule TestPolicyDocument do
  @moduledoc false
  # Only shows what's published, by a base filter on a field only an admin can see
  use Ash.Resource,
    domain: TestPolicyDomain,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  resource do
    base_filter(expr(status == "published"))
  end

  ets do
    private?(true)
  end

  attributes do
    uuid_primary_key(:id)
    attribute(:name, :string, public?: true)
    attribute(:status, :string, public?: true)
  end

  actions do
    defaults([:read, create: [:name, :status]])
  end

  policies do
    policy action_type(:read) do
      authorize_if(always())
    end
  end

  field_policies do
    field_policy :status do
      authorize_if(actor_attribute_equals(:admin, true))
    end

    field_policy :name do
      authorize_if(always())
    end
  end
end
