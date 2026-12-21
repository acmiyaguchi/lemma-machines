"""Run a bridge command using the shared case registry."""
import sys
import conformance

if __name__ == "__main__":
    sys.stdout.write(conformance.bridge(*sys.argv[1:]))
