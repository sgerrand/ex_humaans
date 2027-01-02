defmodule Humaans.QueryTest do
  use ExUnit.Case, async: true

  alias Humaans.Query

  describe "operators" do
    test "eq emits the field as-is" do
      params = Query.new() |> Query.eq(:companyId, "abc") |> Query.to_params()
      assert params == [{"companyId", "abc"}]
    end

    test "in_ encodes a $in suffix and preserves list value" do
      params = Query.new() |> Query.in_(:status, ["active", "onboarding"]) |> Query.to_params()
      assert params == [{"status[$in]", ["active", "onboarding"]}]
    end

    test "nin encodes a $nin suffix" do
      params = Query.new() |> Query.nin(:status, ["archived"]) |> Query.to_params()
      assert params == [{"status[$nin]", ["archived"]}]
    end

    test "gt/gte/lt/lte encode the matching operator" do
      params =
        Query.new()
        |> Query.gt(:createdAt, "2025-01-01")
        |> Query.gte(:updatedAt, "2025-02-01")
        |> Query.lt(:deletedAt, "2025-12-31")
        |> Query.lte(:effectiveDate, "2026-01-01")
        |> Query.to_params()

      assert params == [
               {"createdAt[$gt]", "2025-01-01"},
               {"updatedAt[$gte]", "2025-02-01"},
               {"deletedAt[$lt]", "2025-12-31"},
               {"effectiveDate[$lte]", "2026-01-01"}
             ]
    end

    test "in_ raises when the field already has a $in filter" do
      query = Query.in_(Query.new(), :status, ["a", "b"])

      assert_raise ArgumentError, ~r/"status\[\$in\]" is already set/, fn ->
        Query.in_(query, "status", ["b", "c"])
      end
    end

    test "single-value operators raise when the same filter is already set" do
      for operator <- [&Query.eq/3, &Query.gt/3, &Query.gte/3, &Query.lt/3, &Query.lte/3] do
        query = operator.(Query.new(), :field, "a")

        assert_raise ArgumentError, ~r/is already set/, fn -> operator.(query, "field", "b") end
      end
    end

    test "different operators can be used on the same field" do
      params = Query.new() |> Query.gte(:age, 1) |> Query.lt(:age, 9) |> Query.to_params()
      assert params == [{"age[$gte]", 1}, {"age[$lt]", 9}]
    end

    test "in_ can be used on different fields, and nin more than once on one field" do
      params =
        Query.new()
        |> Query.in_(:status, ["a"])
        |> Query.in_(:personId, ["b"])
        |> Query.nin(:status, ["c"])
        |> Query.nin(:status, ["d"])
        |> Query.to_params()

      assert params == [
               {"status[$in]", ["a"]},
               {"personId[$in]", ["b"]},
               {"status[$nin]", ["c"]},
               {"status[$nin]", ["d"]}
             ]
    end

    test "single-value operators raise when given a list or charlist" do
      operators = [
        {&Query.eq/3, "field"},
        {&Query.gt/3, "field[$gt]"},
        {&Query.gte/3, "field[$gte]"},
        {&Query.lt/3, "field[$lt]"},
        {&Query.lte/3, "field[$lte]"}
      ]

      for {operator, key} <- operators, value <- [["a", "b"], [], ~c"acme"] do
        error = assert_raise ArgumentError, fn -> operator.(Query.new(), :field, value) end
        assert error.message =~ "#{inspect(key)} takes a single value"
      end
    end

    test "accepts string field names" do
      params = Query.new() |> Query.gt("createdAt", "2025-01-01") |> Query.to_params()
      assert params == [{"createdAt[$gt]", "2025-01-01"}]
    end

    test "eq accepts string field names" do
      params = Query.new() |> Query.eq("companyId", "abc") |> Query.to_params()
      assert params == [{"companyId", "abc"}]
    end

    test "preserves insertion order" do
      params =
        Query.new()
        |> Query.eq(:a, 1)
        |> Query.eq(:b, 2)
        |> Query.eq(:c, 3)
        |> Query.to_params()

      assert Enum.map(params, fn {k, _} -> k end) == ["a", "b", "c"]
    end

    test "does not create new atoms for arbitrary field names" do
      field = "field_#{System.unique_integer([:positive])}"
      params = Query.new() |> Query.gt(field, 1) |> Query.to_params()
      [{key, _}] = params
      assert is_binary(key)
    end
  end

  describe "merge/2" do
    test "merges keyword list onto query and normalizes keys to strings" do
      params =
        Query.new()
        |> Query.in_(:status, ["active"])
        |> Query.merge("$limit": 50, "$skip": 0)
        |> Query.to_params()

      assert params == [
               {"status[$in]", ["active"]},
               {"$limit", 50},
               {"$skip", 0}
             ]
    end

    test "merges another Query" do
      a = Query.new() |> Query.eq(:companyId, "abc")
      b = Query.new() |> Query.gt(:createdAt, "2025-01-01")

      params = a |> Query.merge(b) |> Query.to_params()

      assert params == [
               {"companyId", "abc"},
               {"createdAt[$gt]", "2025-01-01"}
             ]
    end

    test "raises when both sides have a $in filter on the same field" do
      query = Query.in_(Query.new(), :personId, ["a", "b"])
      other = Query.in_(Query.new(), :personId, ["b", "c"])

      for more <- [other, ["personId[$in]": ["b", "c"]], ["personId[$in][]": ["c"]]] do
        assert_raise ArgumentError, ~r/"personId\[\$in\]" is already set/, fn ->
          Query.merge(query, more)
        end
      end
    end

    test "raises when a param is already set" do
      query = Query.merge(Query.new(), "$limit": 50)

      assert_raise ArgumentError, ~r/"\$limit" is already set/, fn ->
        Query.merge(query, "$limit": 100)
      end

      assert_raise ArgumentError, ~r/"\$skip" is already set/, fn ->
        Query.merge(query, "$skip": 0, "$skip": 50)
      end
    end

    test "raises when given a non-keyword list" do
      assert_raise ArgumentError, ~r/expects a keyword list/, fn ->
        Query.merge(Query.new(), [1, 2, 3])
      end
    end

    test "raises when list contains non-atom keys" do
      assert_raise ArgumentError, ~r/expects a keyword list/, fn ->
        Query.merge(Query.new(), [{"$limit", 50}])
      end
    end
  end
end
