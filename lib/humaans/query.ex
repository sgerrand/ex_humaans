defmodule Humaans.Query do
  @moduledoc """
  Builder for Humaans API filter query parameters.

  The Humaans API (a Feathers.js application) supports filtering list
  endpoints with operator suffixes like `$in`, `$gt`, etc. Hand-encoding
  these in keyword lists is awkward in Elixir because the keys contain
  characters that don't survive atom literals, e.g.
  `["status[$in]": ["active"]]`. This module provides a small chainable
  builder so callers can express filters readably.

  Field names and operator suffixes are stored as **strings** in the
  resulting params list. This avoids creating new atoms at runtime —
  important because atoms are not garbage-collected and untrusted or
  high-cardinality field names could otherwise exhaust the atom table.
  Req accepts string-keyed params transparently, so callers do not need
  to do anything different.

  ## Example

      query =
        Humaans.Query.new()
        |> Humaans.Query.eq(:companyId, "acme")
        |> Humaans.Query.in_(:status, ["active", "onboarding"])
        |> Humaans.Query.gte(:createdAt, "2025-01-01")
        |> Humaans.Query.to_params()

      Humaans.People.list(client, query)

  ## Supported operators

  * `eq/3` — exact match (no operator suffix)
  * `in_/3` — `$in` (any of)
  * `nin/3` — `$nin` (none of)
  * `gt/3` — `$gt`
  * `gte/3` — `$gte`
  * `lt/3` — `$lt`
  * `lte/3` — `$lte`

  `in_/3` and `nin/3` need at least one value. The default HTTP client raises
  `ArgumentError` when it is given an empty list.

  Pass `in_/3` and `nin/3` a list of strings, not a charlist. Elixir stores a
  charlist as a list of integers, so `~c"ab"` is sent as the numbers `97` and
  `98`, with no error.

  Each filter or param can be set only once, except `$nin`. The API reads a
  repeated key as one list, so a second `$in` filter would match more records,
  not fewer. Setting the same one again, with an operator or `merge/2`, raises
  `ArgumentError`. To match values that are in two lists, work out the shared
  values first and pass those to `in_/3`.

  The other operators take one value. They raise `ArgumentError` when given a
  list, which includes charlists such as `~c"acme"`.

  Field names are accepted as atoms or strings. The Humaans API uses
  camelCase field names (`companyId`, `createdAt`, etc.) — pass them as
  written. Operator-suffixed keys are produced for you.

  Use `merge/2` to combine a query with other params (e.g. pagination):

      Humaans.Query.new()
      |> Humaans.Query.in_(:status, ["active"])
      |> Humaans.Query.merge("$limit": 50)
      |> Humaans.Query.to_params()
  """

  @type field :: atom() | String.t()
  @type value :: any()
  @type t :: %__MODULE__{params: [{String.t(), value()}]}

  defstruct params: []

  @doc "Returns an empty query."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "Adds an equality filter (`field=value`)."
  @spec eq(t(), field(), value()) :: t()
  def eq(query, field, value), do: append_single(query, key(field), value)

  @doc """
  Adds a `$in` filter (`field[$in]=value`).

  Raises `ArgumentError` when the field already has a `$in` filter.
  """
  @spec in_(t(), field(), [value()]) :: t()
  def in_(query, field, values) when is_list(values),
    do: append(query, op_key(field, "in"), values)

  @doc "Adds a `$nin` filter."
  @spec nin(t(), field(), [value()]) :: t()
  def nin(query, field, values) when is_list(values),
    do: append(query, op_key(field, "nin"), values)

  @doc "Adds a `$gt` filter."
  @spec gt(t(), field(), value()) :: t()
  def gt(query, field, value), do: append_single(query, op_key(field, "gt"), value)

  @doc "Adds a `$gte` filter."
  @spec gte(t(), field(), value()) :: t()
  def gte(query, field, value), do: append_single(query, op_key(field, "gte"), value)

  @doc "Adds a `$lt` filter."
  @spec lt(t(), field(), value()) :: t()
  def lt(query, field, value), do: append_single(query, op_key(field, "lt"), value)

  @doc "Adds a `$lte` filter."
  @spec lte(t(), field(), value()) :: t()
  def lte(query, field, value), do: append_single(query, op_key(field, "lte"), value)

  @doc """
  Merges arbitrary params (keyword list or another query) into this query.

  Useful for combining filters with pagination params. Atom keys in the
  keyword list are normalized to strings so the result is uniform.

  Raises `ArgumentError` when given a list that is not a proper keyword
  list (e.g. contains non-tuple elements or non-atom keys), or when the
  result would set the same param twice. Only `$nin` filters can be repeated.
  """
  @spec merge(t(), keyword() | t()) :: t()
  def merge(%__MODULE__{params: params} = query, %__MODULE__{params: more}) do
    put_params(query, params ++ more)
  end

  def merge(%__MODULE__{params: params} = query, more) when is_list(more) do
    unless Keyword.keyword?(more) do
      raise ArgumentError,
            "Humaans.Query.merge/2 expects a keyword list, got: #{inspect(more)}"
    end

    normalized = Enum.map(more, fn {k, v} -> {Atom.to_string(k), v} end)
    put_params(query, params ++ normalized)
  end

  @doc """
  Returns the query as a list of `{string_key, value}` tuples suitable for
  passing as `params` to a resource list function.
  """
  @spec to_params(t()) :: [{String.t(), value()}]
  def to_params(%__MODULE__{params: params}), do: params

  defp append_single(_query, key, value) when is_list(value) do
    raise ArgumentError,
          "#{inspect(key)} takes a single value, got a list: #{inspect(value)}. " <>
            "Use in_/3 or nin/3 to match against several values"
  end

  defp append_single(query, key, value), do: append(query, key, value)

  defp append(%__MODULE__{params: params} = query, key, value) do
    put_params(query, params ++ [{key, value}])
  end

  defp put_params(query, params) do
    # `field[$in]` and `field[$in][]` are the same filter.
    keys = for {key, _value} <- params, do: String.replace_suffix(key, "[]", "")
    repeated = Enum.reject(keys -- Enum.uniq(keys), &String.ends_with?(&1, "[$nin]"))

    case repeated do
      [] ->
        %{query | params: params}

      [key | _] ->
        raise ArgumentError,
              "#{inspect(key)} is already set. Only $nin filters can be repeated, " <>
                "because the API reads a repeated key as one list"
    end
  end

  defp key(field) when is_atom(field), do: Atom.to_string(field)
  defp key(field) when is_binary(field), do: field

  defp op_key(field, op), do: "#{key(field)}[$#{op}]"
end
