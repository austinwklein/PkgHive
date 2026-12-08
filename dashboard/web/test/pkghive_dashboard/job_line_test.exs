defmodule PkgHiveDashboard.JobLineTest do
  use ExUnit.Case, async: true
  alias PkgHiveDashboard.Hive.View

  test "a job that never ran has no line" do
    assert View.job_line(%{}, "prune", 100) == nil
  end

  test "running, failed and finished jobs" do
    assert {:running, _} = View.job_line(%{"prune" => %{"state" => "running"}}, "prune", 100)
    assert {:error, "Failed: boom"} = View.job_line(%{"prune" => %{"state" => "failed", "error" => "boom"}}, "prune", 100)

    done = %{"upgrade" => %{"state" => "done", "at" => 90, "finished" => 95,
             "result" => %{"peer" => 2, "cached" => 1, "mirror" => 0, "failed" => 0, "error" => nil}}}
    assert {:ok, text} = View.job_line(done, "upgrade", 100)
    assert text =~ "2 fetched from peers"
  end

  test "a skipped pass is shown as a warning with the reason" do
    skipped = %{"upgrade" => %{"state" => "done", "at" => 90, "finished" => 95,
                "result" => %{"peer" => 0, "cached" => 0, "mirror" => 0, "failed" => 0, "error" => "skipped: free disk space is below the configured minimum"}}}
    assert {:warn, text} = View.job_line(skipped, "upgrade", 100)
    assert text =~ "skipped"
  end
end
