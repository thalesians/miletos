# ΜΙΛΗΤΟΣ research edition

The standard quant/ML research toolkit:  PROFILE=research ./prep.sh -t pc

- Compilers: gcc, g++, gfortran, make, cmake (Debian)
- LaTeX: pdflatex, BibTeX, biber, latexmk (Debian TeX Live)
- Python environment in /opt/miletos/research (pip, on everyone's PATH):
  NumPy, pandas, SciPy, scikit-learn, matplotlib, PyTorch (CPU),
  TensorFlow, Keras, JupyterLab, Notebook
- Tools: miletos-research-check (versions and smoke tests)

Versions: the first build resolves the newest compatible Python packages and
records them in requirements.lock.<arch> here; later builds install exactly
those. Re-resolve with PIP_UPDATE=1. Add packages to requirements.txt.

Files: packages.txt (Debian), requirements.txt (pip), setup-rootfs.sh (runs
inside the image while it is built), overlay/ (PATH setup, tools).
