{
    description = "BlueI2C: Bluespec layer over verilog-i2c";

    inputs = {
        nixpkgs.url = "github:NixOS/nixpkgs/c9bfd86ed684d27e63b0ff9ebb18699f84f27a3b";
        flake-utils.url = "github:numtide/flake-utils";
    };

    outputs = { self, flake-utils, nixpkgs }:
        flake-utils.lib.eachSystem [ "x86_64-linux" ] (system:
            let
                pkgs = import nixpkgs {
                    inherit system;
                };
            in {
                devShells.default = pkgs.mkShellNoCC {
                    packages = with pkgs; [
                        gnumake
                        python3
                        bluespec
                        iverilog
                        yosys
                    ];
                };
            }
        );
}
