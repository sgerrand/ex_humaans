defmodule Humaans.HTTPClient.Req do
  @moduledoc """
  Default HTTP client implementation using `Req`.

  This module is used by default when you create a new Humaans client without
  specifying a custom HTTP client.

  ## Rate-limit retries

  By default this client enables Req's `:transient` retry strategy with
  `max_retries: 3`. That means responses with status 408, 429, 500, 502, 503,
  and 504 are automatically retried with exponential backoff, honouring the
  `Retry-After` header when the API includes one. For the Humaans API the
  practical effect is that bursty bulk reads no longer fail outright on a
  single rate-limit hit.

  To opt out, set `retry: false` in your `:req_options`:

      Humaans.new(access_token: "...", req_options: [retry: false])

  ## List query params

  A list value is sent as a repeated key, which is the format the Humaans API
  expects for `$in` and `$nin` filters. For example,
  `[{"status[$in]", ["active", "onboarding"]}]` becomes
  `status[$in]=active&status[$in]=onboarding`.

  A list with one item is sent with `[]` after the key, so that it still reads
  as a list: `[{"status[$in]", ["active"]}]` becomes `status[$in][]=active`.

  An empty list raises `ArgumentError`. Leaving the filter out would return
  every record, which is rarely what the caller meant.

  Use strings, not charlists, as values. Elixir stores a charlist as a list of
  integers, so `~c"ab"` is sent as the numbers `97` and `98`, with no error.

  ## Customization

  For most tweaks (timeouts, retries, plugins), pass `:req_options` directly
  to `Humaans.new/1`. They are merged into the Req client config:

      Humaans.new(
        access_token: "...",
        req_options: [connect_options: [timeout: 30_000], retry: :transient]
      )

  Params set in `:req_options` are sent with every request. A param passed to a
  request replaces the default with the same name.

  If you need to wrap or replace the entire request pipeline, implement your
  own module satisfying `Humaans.HTTPClient.Behaviour` and pass it via
  `:http_client`:

  ```elixir
  defmodule MyCustomReqClient do
    @behaviour Humaans.HTTPClient.Behaviour

    @impl true
    def request(client, opts) do
      Req.new(base_url: client.base_url, auth: {:bearer, client.access_token})
      |> Req.merge(opts)
      # Add custom Req plugins or middleware here
      |> Req.request()
    end
  end
  ```

  Req cannot encode list values in `:params`, so this example does not support
  `Humaans.Query.in_/3` or `Humaans.Query.nin/3`. To support them, turn each
  list into the format above before calling `Req.merge/2`.
  """

  @behaviour Humaans.HTTPClient.Behaviour

  @doc """
  Makes an HTTP request to the Humaans API using `Req`.

  ## Parameters

  - `client` - `Humaans` struct containing configuration
  - `opts` - Request options to be merged with the Req client

  ## Returns

  - `{:ok, response}` - Successful response with parsed body
  - `{:error, reason}` - Error with reason
  """
  @impl true
  def request(client, opts) do
    opts =
      case Keyword.get(opts, :method) do
        method when method in [:patch, :post, :put] ->
          case Keyword.get(opts, :body) do
            nil ->
              opts

            body ->
              opts
              |> Keyword.delete(:body)
              |> Keyword.put(:json, body)
          end

        _ ->
          opts
      end

    {default_params, req_options} =
      (Map.get(client, :req_options) || [])
      |> Keyword.drop([:base_url, :auth])
      |> Keyword.pop(:params)

    opts = put_params(opts, default_params || [])

    base =
      [retry: :transient, max_retries: 3]
      |> Keyword.merge(req_options)
      |> Keyword.merge(
        base_url: client.base_url,
        auth: {:bearer, client.access_token}
      )

    base
    |> Req.new()
    |> Req.merge(opts)
    |> Req.request()
  end

  # Req merges params with `Keyword.merge/2`, which rejects string keys. Merge
  # them here so that client defaults work with params from `Humaans.Query`.
  defp put_params(opts, default_params) do
    params = Keyword.get(opts, :params) || []
    names = MapSet.new(params, &param_name/1)
    defaults = Enum.reject(default_params, &(param_name(&1) in names))

    case defaults ++ Enum.to_list(params) do
      [] -> Keyword.delete(opts, :params)
      params -> Keyword.put(opts, :params, Enum.flat_map(params, &expand_param/1))
    end
  end

  defp param_name({key, _value}), do: key |> to_string() |> String.replace_suffix("[]", "")

  defp expand_param({key, []}) do
    raise ArgumentError, "query param #{inspect(to_string(key))} is an empty list"
  end

  # A single bare key looks the same as a plain value, so mark it as a list.
  defp expand_param({key, [value]}), do: [{list_key(to_string(key)), value}]
  defp expand_param({key, values}) when is_list(values), do: Enum.map(values, &{key, &1})
  defp expand_param(param), do: [param]

  defp list_key(key), do: if(String.ends_with?(key, "[]"), do: key, else: key <> "[]")
end
