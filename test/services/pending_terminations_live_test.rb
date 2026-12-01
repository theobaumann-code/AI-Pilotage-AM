require "test_helper"

class PendingTerminationsLiveTest < ActiveSupport::TestCase
  FakeMcp = Struct.new(:letters, :calls) do
    def terminations(**range)
      calls << range
      raise letters if letters.is_a?(Exception)
      letters
    end
  end
  FakeContext = Struct.new(:rows) do
    attr_reader :sql
    def query(sql)
      @sql = sql
      rows
    end
  end

  setup do
    # Tuesday 10:00 in Paris: inside the BO window.
    travel_to Time.zone.parse("2026-11-10T09:00:00Z")
    SidecareMcpClient.pause_store = ActiveSupport::Cache::MemoryStore.new
    AppSetting.instance.update!(pending_terminations_imported_through: Date.new(2026, 10, 27), pending_terminations_synced_at: Time.current)
    BiAccount.create!(kind: "set", bi_id: 10, name: "Compte", am_email: "am@example.com", arr: 5000, synced_at: Time.current)
    [ 1, 2, 3 ].each do |id|
      BiPendingTermination.create!(bi_id: id, name: "Contrat #{id}", user_pro_id: 20, account_kind: "set", account_bi_id: 10,
        terminable_type: "InternalContract", terminable_id: 77, contract_arr: 1000, synced_at: Time.current)
    end
    @cache = ActiveSupport::Cache::MemoryStore.new
  end

  teardown do
    SidecareMcpClient.pause_store = nil
  end

  def letter(id, status: "termination_waiting_for_signature", **attributes)
    { "id" => id, "company" => { "id" => 20, "social_name" => "Client en direct" }, "operation_status" => status,
      "product_type" => "health_mutual", "terminable" => { "type" => "InternalContract", "contract_id" => 77 },
      "created_at" => "2026-10-27T23:30:00Z", "updated_at" => "2026-10-28T09:00:00+01:00",
      "termination_date" => "2026-12-31" }.merge(attributes.stringify_keys)
  end

  def reader(letters, context_rows = [])
    @mcp = FakeMcp.new(letters, [])
    @context = FakeContext.new(context_rows)
    PendingTerminationsLive.new(client: @mcp, context_client: @context, cache: @cache)
  end

  def facts(id)
    { "id" => id, "account_kind" => "set", "account_bi_id" => 10, "contract_arr" => 1200 }
  end

  test "overlays new and changed letters with their current status and collège, preserves untouched BI letters" do
    letters = [ letter(1, status: "termination_signed_in_analysis"), letter(2, status: "termination_canceled"),
      letter(4, college_type: "no_cadre"), letter(5, created_at: "2025-12-31T22:30:00Z") ]
    service = reader(letters, [ facts(1), facts(2), facts(4) ])
    result = service.read
    assert_nil result.error
    assert result.connected
    assert_equal [ 1, 2, 3, 4 ], result.rows.map { |row| row.first.bi_id }.sort,
      "signed and canceled letters stay with their new status; one created before 2026 is not followed"
    by_id = result.rows.to_h { |termination, _| [ termination.bi_id, termination ] }
    assert_equal [ "Signée - en analyse", "Annulée", "En attente de signature" ], by_id.values_at(1, 2, 4).map(&:status_label)
    assert_equal 2, by_id[4].college_type
    assert_equal "Compte", result.rows.first.last.name, "each row comes with its BI account"
    fresh = by_id[4]
    assert_equal Date.new(2026, 10, 28), fresh.created_on, "creation date uses Paris"
    assert_equal 1200, fresh.contract_arr
    assert_equal "Client en direct", fresh.social_name
    assert_match "1 + 0.1532", @context.sql
    assert_equal [ 1, 2, 3 ], BiPendingTermination.order(:bi_id).pluck(:bi_id), "BI is never overwritten"
    assert_equal [ { from: Date.new(2026, 10, 27), through: Time.current.in_time_zone("Europe/Paris").to_date } ], @mcp.calls
  end

  test "an empty delta preserves old pending letters, including ones older than the MCP window" do
    result = reader([]).read
    assert_nil result.error
    assert_equal [ 1, 2, 3 ], result.rows.map { |row| row.first.bi_id }.sort
  end

  test "failed or malformed reads keep the whole BI snapshot and report no live timestamp" do
    [ SidecareMcpClient::Error.new("Indisponible"), [ letter(1, status: "unknown") ], [ letter(1), letter(1) ],
      [ letter(1, termination_date: "bad") ] ].each do |letters|
      result = reader(letters).read(force: true)
      assert result.error
      assert_nil result.read_at
      assert_equal [ 1, 2, 3 ], result.rows.map { |row| row.first.bi_id }.sort
    end
  end

  test "successful reads share a five-minute cache and manual refresh bypasses it" do
    service = reader([])
    service.read
    service.read
    assert_equal 1, @mcp.calls.size
    travel 4.minutes
    service.read
    assert_equal 1, @mcp.calls.size
    service.read(force: true)
    assert_equal 2, @mcp.calls.size
    travel 6.minutes
    service.read
    assert_equal 3, @mcp.calls.size
  end

  test "outside weekdays 9:00-18:00 the BO is not read: the last read is kept, or BI alone" do
    travel_to Time.zone.parse("2026-11-10T17:30:00Z") # 18:30 in Paris
    service = reader([ letter(1, status: "termination_canceled") ], [ facts(1) ])
    result = service.read
    assert_empty @mcp.calls
    assert_nil result.read_at
    assert_equal false, result.live_window
    assert_nil result.error
    # A manual refresh still reads the BO, then the next page views keep that read without calling it.
    assert service.read(force: true).read_at
    travel_to Time.zone.parse("2026-11-14T10:00:00Z") # Saturday
    result = service.read
    assert_equal 1, @mcp.calls.size
    assert result.read_at
    assert_equal "Annulée", result.rows.to_h { |termination, _| [ termination.bi_id, termination ] }[1].status_label
  end

  test "a failed read keeps the last successful read with the error, and is not cached" do
    service = reader([ letter(1, status: "termination_canceled") ], [ facts(1) ])
    first = service.read
    @mcp.letters = SidecareMcpClient::Error.new("Lectures BO SideCare en pause jusqu'à 10h15.")
    travel 6.minutes
    result = service.read
    assert_equal first.read_at, result.read_at
    assert_match "pause", result.error
    service.read
    assert_equal 3, @mcp.calls.size, "a failure is not cached: the client pause stops the BO calls"
  end

  test "missing context fails the entire overlay instead of dropping a new pending letter" do
    result = reader([ letter(4) ]).read
    assert result.error
    assert_nil result.read_at
    assert_equal 3, result.rows.size
  end

  test "BI watermark is required before live reads" do
    AppSetting.instance.update!(pending_terminations_imported_through: nil)
    result = reader([]).read
    assert_match "initialiser", result.error
    assert_empty @mcp.calls
  end
end
