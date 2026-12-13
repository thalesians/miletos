# ΜΙΛΗΤΟΣ research edition: python, pip and jupyter from /opt/miletos/research.
case ":$PATH:" in
  *:/opt/miletos/research/bin:*) ;;
  *) PATH="/opt/miletos/research/bin:$PATH" ;;
esac
export PATH
# Keep TensorFlow's start-up chatter down (errors still shown).
export TF_CPP_MIN_LOG_LEVEL="${TF_CPP_MIN_LOG_LEVEL:-1}"
