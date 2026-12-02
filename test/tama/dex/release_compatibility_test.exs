defmodule Tama.Dex.ReleaseCompatibilityTest do
  use ExUnit.Case, async: true

  import Tama.Dex.TestSupport.Cassettes, only: [build!: 4]
  import Tama.Dex.TestSupport.Documents, only: [document: 3]

  alias Tama.Dex.Cassette
  alias Tama.Dex.Index

  @moduletag :integration
  @moduletag :tmp_dir

  test "imports a v0.1.0 release cassette alongside a v2 cassette", %{tmp_dir: dir} do
    released = System.fetch_env!("TAMA_DEX_RELEASE_CASSETTE")

    assert {:ok,
            %{
              name: "opsmaru_incus",
              format: "tama-cassette/1",
              profile: "tama-operations/1",
              tama_dex_version: "0.1.0",
              sha256: pin
            }} = Cassette.verify(released)

    dotted = document("exos", ["process.observe"], profile: "tama-operations/2")
    built = build!(dir, "exos.tama-cassette", [dotted], name: "exos", version: "1.0.0")

    for {mode, opts} <- [copy: [sha256: pin], rebuild: []] do
      index = start_supervised!({Index, path: :memory}, id: mode)

      assert {:ok, %{cassette: "opsmaru_incus", mode: ^mode}} =
               Tama.Dex.import(index, released, opts)

      assert {:ok, %{cassette: "exos"}} = Tama.Dex.import(index, built.path)

      assert {:ok, %{results: results}} =
               Tama.Dex.search(index, nil, scopes: ["incus.read", "test.read"])

      assert Enum.sort(Enum.map(results, &{&1.cassette, &1.operation_id})) == [
               {"exos", "process.observe"},
               {"opsmaru_incus", "incus_instance_list"}
             ]
    end
  end
end
