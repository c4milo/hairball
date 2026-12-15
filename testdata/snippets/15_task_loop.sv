// Testbench style code: a task that waits for a signal, with a time limit.
module task_loop (
  input logic clk,
  input logic ack
);
  localparam int TIMEOUT = 100;

  task automatic wait_for_ack(output bit ok);
    ok = 1'b0;
    repeat (TIMEOUT) begin
      @(posedge clk);
      if (ack) begin
        ok = 1'b1;
        return;
      end
    end
  endtask
endmodule
