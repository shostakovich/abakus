defmodule AbakusWeb.SyncController do
  @moduledoc """
  The sync API for a signed-in device (`sync/PROTOCOL.md`, `AbakusWeb.DeviceAuth`). Sync applies the device's
  messages and answers with the other writers' messages after its cursor and who the device is (`Abakus.Devices`);
  with nothing to send or receive it waits up to 25 seconds for a write it reads, woken over PubSub, is refused once
  woken if the device was signed out meanwhile, and answers at once if what its user reads changed. A device that
  names the last day of the ECB rates it holds gets the newer ones with the answer.
  Snapshot answers with every synced row for a newly signed-in device.
  """
  use AbakusWeb, :controller

  alias Abakus.{Devices, LocalTime, Sync}
  alias Abakus.Kasse.Rates
  alias AbakusWeb.DeviceAuth

  @limit 1000

  def sync(conn, params) do
    %{current_scope: scope, current_device: device} = conn.assigns

    with {:ok, cursor} <- cursor(params["cursor"]),
         {:ok, messages} <- messages(params["messages"]),
         {:ok, rates} <- ecb_rates(scope, params),
         {:ok, stored} <- Sync.apply_messages(scope, device.id, messages),
         :ok <- Devices.synced(device),
         scope = if(stored > 0, do: Devices.reload_scope(scope), else: scope),
         {scope, {messages, cursor, more?}} <-
           pull(scope, device, cursor, messages == [] and rates in [nil, %{}]) do
      answer =
        Map.merge(
          %{cursor: cursor, messages: Enum.map(messages, &message/1), more: more?},
          Devices.identity(scope)
        )

      json(conn, if(rates, do: Map.put(answer, :ecb_rates, rates), else: answer))
    else
      :signed_out -> DeviceAuth.refuse_token(conn)
      {:error, reason} -> refuse(conn, reason)
    end
  end

  def snapshot(conn, _params) do
    %{current_scope: scope, current_device: device} = conn.assigns
    Devices.synced(device)
    json(conn, Sync.snapshot(scope))
  end

  defp cursor(nil), do: {:ok, 0}
  defp cursor(cursor) when is_integer(cursor) and cursor >= 0, do: {:ok, cursor}
  defp cursor(_cursor), do: {:error, :invalid_cursor}

  defp messages(nil), do: {:ok, []}
  defp messages(messages) when is_list(messages), do: {:ok, messages}
  defp messages(_messages), do: {:error, :invalid_messages}

  # Only a device that asks for them gets them, and only while it holds the Kasse.
  defp ecb_rates(scope, params) do
    with {:ok, last_day} <- Map.fetch(params, "ecb_rates_after"),
         {:ok, last_day} <- rates_after(last_day) do
      {:ok, if(Sync.group?(scope), do: Rates.device_ecb_rates(scope, last_day), else: %{})}
    else
      :error -> {:ok, nil}
      {:error, _reason} = error -> error
    end
  end

  defp rates_after(nil), do: {:ok, nil}

  defp rates_after(date) when is_binary(date) do
    case Date.from_iso8601(date) do
      {:ok, date} -> {:ok, date}
      {:error, _reason} -> {:error, :invalid_ecb_rates_after}
    end
  end

  defp rates_after(_date), do: {:error, :invalid_ecb_rates_after}

  defp pull(scope, device, cursor, false = _wait?),
    do: {scope, Sync.pull(scope, cursor, device.id, @limit)}

  defp pull(scope, device, cursor, true = _wait?) do
    Sync.subscribe_messages(scope)

    deadline =
      System.monotonic_time(:millisecond) + Application.get_env(:abakus, :sync_wait, 25_000)

    try do
      wait(scope, device, cursor, deadline)
    after
      Sync.unsubscribe_messages(scope)
      flush_written()
    end
  end

  defp wait(scope, device, cursor, deadline) do
    case Sync.pull(scope, cursor, device.id, @limit) do
      {[], cursor, false} ->
        id = device.id

        receive do
          {:written, writer} when writer != id -> woken(scope, device, cursor, deadline)
        after
          max(deadline - System.monotonic_time(:millisecond), 0) -> {scope, {[], cursor, false}}
        end

      pulled ->
        {scope, pulled}
    end
  end

  # What woke the request may have signed the device out or changed what its user reads, as an archive does; its
  # access token may have run out or been refreshed meanwhile.
  defp woken(scope, device, cursor, deadline) do
    if Devices.signed_in?(device) do
      now = Devices.reload_scope(scope)

      if Devices.identity(now) == Devices.identity(scope),
        do: wait(now, device, cursor, deadline),
        else: {now, {[], cursor, false}}
    else
      :signed_out
    end
  end

  # The connection's process serves its next request too.
  defp flush_written do
    receive do
      {:written, _writer} -> flush_written()
    after
      0 -> :ok
    end
  end

  defp message(message) do
    %{
      table: message.table,
      row_id: message.row_id,
      column: message.column,
      value: JSON.decode!(message.value),
      clock: message.clock
    }
  end

  defp refuse(conn, {:clock_ahead, clock}) do
    conn
    |> put_status(:bad_request)
    |> json(%{
      error: "clock_ahead",
      clock: clock,
      server_time: DateTime.to_iso8601(LocalTime.utc_now()),
      message: "Die Uhr dieses Geräts geht vor. Bitte stelle sie richtig."
    })
  end

  defp refuse(conn, reason) do
    conn
    |> put_status(:bad_request)
    |> json(%{error: "invalid_request", detail: inspect(reason)})
  end
end
